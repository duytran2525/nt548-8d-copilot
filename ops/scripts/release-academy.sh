#!/usr/bin/env bash
set -euo pipefail

artifact_dir=${1:?Expected the directory containing verified images}
gitops=${GITOPS_DIR:-/srv/eightd/gitops}
node=${ACADEMY_NODE:-/usr/local/lib/eightd/academy-node}
source_commit=${GITHUB_SHA:?Expected the source revision}
run_id=${GITHUB_RUN_ID:-manual-$(date -u +%Y%m%dT%H%M%SZ)}
release_mode=${RELEASE_MODE:-upgrade}
simulate_fault=${SIMULATE_FAULT:-false}
manifests=${GITOPS_MANIFESTS:-ops/k8s}
report_id=${EIGHTD_SMOKE_REPORT_ID:-}
report_hash=${EIGHTD_EXPECTED_REPORT_SHA256:-}

fail() {
    printf 'ERROR: %s\n' "$1" >&2
    exit 1
}

[[ $source_commit =~ ^[a-f0-9]{40}$ ]] || { echo 'Invalid source commit SHA.' >&2; exit 2; }
[[ $run_id =~ ^[a-zA-Z0-9._-]{1,64}$ ]] || { echo 'Invalid run ID.' >&2; exit 2; }
[[ $release_mode == "upgrade" || $release_mode == "bootstrap" ]] || { echo 'RELEASE_MODE must be upgrade or bootstrap.' >&2; exit 2; }
[[ -f $manifests/kustomization.yaml ]] || { echo 'Missing GitOps kustomization.' >&2; exit 2; }

read_model_version() {
    local file=$1
    sed -nE 's/.*"model(Version|_version)"[[:space:]]*:[[:space:]]*"([a-f0-9]{16})".*/\2/p' "$file" | head -n 1
}

read_gitops_model_version() {
    local rev=$1
    git -C "$gitops" show "$rev:ops/k8s/release.json" 2>/dev/null \
        | sed -nE 's/.*"modelVersion"[[:space:]]*:[[:space:]]*"([a-f0-9]{16})".*/\1/p' | head -n 1
}

print_operator_recovery() {
    local reason=$1
    printf 'RECOVERY REQUIRED (%s). Keep gate closed and inspect:\n' "$reason" >&2
    printf '  git -C %s rev-parse HEAD && git -C %s status --short\n' "$gitops" "$gitops" >&2
    printf '  sudo -n %s gate status\n' "$node" >&2
    printf '  sudo -n %s verify <verified_rev> <report_id> <report_sha256> <expected_model>\n' "$node" >&2
    printf '  sudo -n %s gate open %s  # only after verifying HEAD and ownerRun\n' "$node" "$run_id" >&2
}

manifest_source=()
if [[ -n ${GITOPS_MANIFESTS:-} ]]; then
    manifest_revision=$(git -C "$manifests" rev-parse HEAD)
    manifest_source=(-m "GitOps-Source: $manifest_revision")
fi

mapfile -t images < "$artifact_dir/images.txt"
[[ ${#images[@]} -eq 3 && ${images[0]} =~ ^eightd-frontend:verified-[a-f0-9]{12}$ \
   && ${images[1]} =~ ^eightd-backend:verified-[a-f0-9]{12}$ \
   && ${images[2]} =~ ^eightd-model:verified-[a-f0-9]{12}$ ]] || { echo 'Invalid verified image list.' >&2; exit 2; }

[[ -f $artifact_dir/model-metrics.json ]] || fail "Missing model-metrics.json in release artifact bundle."
new_model=$(read_model_version "$artifact_dir/model-metrics.json" || true)
[[ $new_model =~ ^[a-f0-9]{16}$ ]] || fail "Invalid model version in model-metrics.json."

exec 9>"$gitops/.git/eightd-release.lock"
flock -n 9

old_revision=$(git -C "$gitops" rev-parse --verify HEAD 2>/dev/null || true)

# ── BOOTSTRAP MODE (explicit empty-cluster initialization only) ───────────────
if [[ $release_mode == "bootstrap" ]]; then
    [[ $simulate_fault != true ]] || fail "simulate_fault=true is forbidden during bootstrap."
    [[ -z $old_revision ]] || fail "GitOps repo already has revision $old_revision; use RELEASE_MODE=upgrade."

    for component in frontend backend model; do
        gzip -dc -- "$artifact_dir/$component.tar.gz" | sudo -n "$node" import
    done

    mkdir -p "$gitops/ops/k8s"
    rsync -a --delete "$manifests/" "$gitops/ops/k8s/"
    EIGHTD_RELEASE_ARTIFACT_DIR="$artifact_dir" \
        node ops/scripts/set-release.mjs "$gitops/ops/k8s/kustomization.yaml" "${images[@]}"
    git -C "$gitops" add ops/k8s
    git -C "$gitops" -c user.name='NT548 release' -c user.email='nt548-release@eightd.local' \
        commit -m "Bootstrap $source_commit" "${manifest_source[@]}"
    candidate=$(git -C "$gitops" rev-parse HEAD)
    candidate_model=$(read_gitops_model_version "$candidate" || true)
    [[ $candidate_model =~ ^[a-f0-9]{16}$ ]] || fail "Bootstrap release.json missing valid modelVersion."

    sudo -n "$node" verify "$candidate" "$candidate_model"
    # Confirm PostgreSQL release gate was initialized cleanly by backend migrate.
    gate_state=$(sudo -n "$node" gate status) || fail "Bootstrap did not initialize nt548_release_gate."
    printf '%s\n' "$gate_state" | grep -Eq '"closed"[[:space:]]*:[[:space:]]*false' \
        || fail "Bootstrap gate is not open: $gate_state"
    printf 'Bootstrapped and verified %s (model=%s)\n' "$candidate" "$candidate_model"
    exit 0
fi

# ── UPGRADE MODE (strict report ID + SHA-256 + modelVersion required) ─────────
[[ -n $old_revision ]] || fail "GitOps repo is empty. Run explicit RELEASE_MODE=bootstrap first."
[[ $report_id =~ ^[0-9a-fA-F-]{36}$ ]] || fail "Upgrade requires EIGHTD_SMOKE_REPORT_ID (UUID)."
[[ $report_hash =~ ^[a-f0-9]{64}$ ]] || fail "Upgrade requires EIGHTD_EXPECTED_REPORT_SHA256 (64-char hex)."

old_model=$(read_gitops_model_version "$old_revision" || true)
[[ $old_model =~ ^[a-f0-9]{16}$ ]] || fail "Baseline revision $old_revision missing ops/k8s/release.json modelVersion; upgrade blocked."

# Fail closed if gate table is missing or DB is unreachable (never treat as empty cluster).
sudo -n "$node" gate status >/dev/null || fail "Release gate unavailable on target DB; verify baseline migration first."

# Verify the currently deployed good revision strictly BEFORE importing or closing admission.
sudo -n "$node" verify "$old_revision" "$report_id" "$report_hash" "$old_model"

for component in frontend backend model; do
    gzip -dc -- "$artifact_dir/$component.tar.gz" | sudo -n "$node" import
done

abort_before_commit() {
    local reason=$1
    local current_head
    current_head=$(git -C "$gitops" rev-parse --verify HEAD 2>/dev/null || true)
    if [[ $current_head != "$old_revision" ]]; then
        print_operator_recovery "$reason and HEAD changed from $old_revision to ${current_head:-<empty>}"
        exit 1
    fi
    if ! sudo -n "$node" verify "$old_revision" "$report_id" "$report_hash" "$old_model"; then
        print_operator_recovery "$reason and old revision verification failed"
        exit 1
    fi
    if ! sudo -n "$node" gate open "$run_id"; then
        print_operator_recovery "$reason and gate open failed"
        exit 1
    fi
    printf 'Aborted before commit (%s); revision %s preserved and gate reopened.\n' "$reason" "$old_revision" >&2
    exit 1
}

sudo -n "$node" gate close "$run_id"

if ! sudo -n "$node" gate wait "$run_id"; then
    abort_before_commit "drain timed out"
fi

if ! (mkdir -p "$gitops/ops/k8s" && rsync -a --delete "$manifests/" "$gitops/ops/k8s/"); then
    abort_before_commit "manifest rsync failed"
fi

fault=()
if [[ $simulate_fault == true ]]; then fault=(fault); fi
if ! EIGHTD_RELEASE_ARTIFACT_DIR="$artifact_dir" \
    node ops/scripts/set-release.mjs "$gitops/ops/k8s/kustomization.yaml" "${images[@]}" "${fault[@]}"; then
    abort_before_commit "set-release metadata generation failed"
fi

if ! git -C "$gitops" add ops/k8s; then
    abort_before_commit "git add failed"
fi

if git -C "$gitops" diff --cached --quiet; then
    if ! sudo -n "$node" gate open "$run_id"; then
        print_operator_recovery "no-op release gate open failed"
        exit 1
    fi
    printf 'Verified revision already deployed: %s\n' "$old_revision"
    exit 0
fi

if ! git -C "$gitops" -c user.name='NT548 release' -c user.email='nt548-release@eightd.local' \
    commit -m "Deploy $source_commit" "${manifest_source[@]}"; then
    abort_before_commit "git commit failed"
fi

candidate=$(git -C "$gitops" rev-parse HEAD)
candidate_model=$(read_gitops_model_version "$candidate" || true)
[[ $candidate_model =~ ^[a-f0-9]{16}$ ]] || candidate_model=$new_model

smoke_log=$(mktemp)
trap 'rm -f -- "$smoke_log"' EXIT
if sudo -n "$node" verify "$candidate" "$report_id" "$report_hash" "$candidate_model" 2>&1 | tee "$smoke_log"; then
    if [[ $simulate_fault == true ]]; then
        echo 'The fault exercise unexpectedly passed.' >&2
    else
        if ! sudo -n "$node" gate open "$run_id"; then
            print_operator_recovery "post-verify gate open failed"
            exit 1
        fi
        printf 'Deployed and verified %s (model=%s)\n' "$candidate" "$candidate_model"
        exit 0
    fi
fi

# After commit, keep the gate closed unless HEAD is exactly the candidate we committed
# AND rollback verification against the old revision (and old model) succeeds.
if [[ $(git -C "$gitops" rev-parse HEAD) != "$candidate" ]]; then
    print_operator_recovery "concurrent GitOps commit detected during rollback"
    exit 1
fi
started=$(date +%s)
started_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)
git -C "$gitops" -c user.name='NT548 release' -c user.email='nt548-release@eightd.local' revert --no-edit "$candidate"
restored=$(git -C "$gitops" rev-parse HEAD)
if ! sudo -n "$node" verify "$restored" "$report_id" "$report_hash" "$old_model"; then
    print_operator_recovery "restored revision verification failed"
    exit 1
fi
elapsed=$(( $(date +%s) - started ))
ended_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)
if ! sudo -n "$node" gate open "$run_id"; then
    print_operator_recovery "post-rollback gate open failed"
    exit 1
fi
printf 'Rollback recovered %s in %s seconds (%s -> %s)\n' "$restored" "$elapsed" "$started_utc" "$ended_utc"
if [[ $simulate_fault == true ]] && grep -Eq '/api/cnma/EIGHTD_SRV/Reports\([^)]*\).*returned HTTP 503' "$smoke_log"; then
    echo 'Controlled Reports API HTTP 503 failure and recovery verified.'
    exit 0
fi
exit 1
