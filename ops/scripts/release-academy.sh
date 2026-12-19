#!/usr/bin/env bash
set -euo pipefail

artifact_dir=${1:?Expected the directory containing verified images}
gitops=${GITOPS_DIR:-/srv/eightd/gitops}
node=${ACADEMY_NODE:-/usr/local/lib/eightd/academy-node}
source_commit=${GITHUB_SHA:?Expected the source revision}
run_id=${GITHUB_RUN_ID:-manual-$(date -u +%Y%m%dT%H%M%SZ)}
simulate_fault=${SIMULATE_FAULT:-false}
manifests=${GITOPS_MANIFESTS:-ops/k8s}
report_id=${EIGHTD_SMOKE_REPORT_ID:-}
report_hash=${EIGHTD_EXPECTED_REPORT_SHA256:-}

[[ $source_commit =~ ^[a-f0-9]{40}$ ]] || { echo 'Invalid source commit SHA.' >&2; exit 2; }
[[ $run_id =~ ^[a-zA-Z0-9._-]{1,64}$ ]] || { echo 'Invalid run ID.' >&2; exit 2; }
[[ -f $manifests/kustomization.yaml ]] || { echo 'Missing GitOps kustomization.' >&2; exit 2; }
if [[ -n $report_id ]]; then
    [[ $report_id =~ ^[0-9a-fA-F-]{36}$ ]] || { echo 'Invalid EIGHTD_SMOKE_REPORT_ID.' >&2; exit 2; }
fi
if [[ -n $report_hash ]]; then
    [[ -n $report_id && $report_hash =~ ^[a-f0-9]{64}$ ]] || { echo 'Invalid EIGHTD_EXPECTED_REPORT_SHA256.' >&2; exit 2; }
fi

read_model_version() {
    local file=$1
    sed -nE 's/.*"model(Version|_version)"[[:space:]]*:[[:space:]]*"([a-f0-9]{16})".*/\2/p' "$file" | head -n 1
}

read_gitops_model_version() {
    local rev=$1
    git -C "$gitops" show "$rev:ops/k8s/release.json" 2>/dev/null \
        | sed -nE 's/.*"modelVersion"[[:space:]]*:[[:space:]]*"([a-f0-9]{16})".*/\1/p' | head -n 1
}

build_verify_args() {
    local rev=$1
    local expected_model=$2
    verify_args=("$rev")
    if [[ -n $report_id && -n $report_hash && -n $expected_model ]]; then
        verify_args+=("$report_id" "$report_hash" "$expected_model")
    fi
}

manifest_source=()
if [[ -n ${GITOPS_MANIFESTS:-} ]]; then
    manifest_revision=$(git -C "$manifests" rev-parse HEAD)
    manifest_source=(-m "GitOps-Source: $manifest_revision")
fi

exec 9>"$gitops/.git/eightd-release.lock"
flock -n 9

old_revision=$(git -C "$gitops" rev-parse --verify HEAD 2>/dev/null || true)
old_model=""
if [[ -n $old_revision ]]; then
    old_model=$(read_gitops_model_version "$old_revision" || true)
    build_verify_args "$old_revision" "$old_model"
    sudo -n "$node" verify "${verify_args[@]}"
elif [[ $simulate_fault == true ]]; then
    echo 'Establish a good revision before the rollback exercise.' >&2
    exit 1
fi

mapfile -t images < "$artifact_dir/images.txt"
[[ ${#images[@]} -eq 3 && ${images[0]} =~ ^eightd-frontend:verified-[a-f0-9]{12}$ \
   && ${images[1]} =~ ^eightd-backend:verified-[a-f0-9]{12}$ \
   && ${images[2]} =~ ^eightd-model:verified-[a-f0-9]{12}$ ]] || exit 2

new_model=""
if [[ -f $artifact_dir/model-metrics.json ]]; then
    new_model=$(read_model_version "$artifact_dir/model-metrics.json" || true)
    [[ $new_model =~ ^[a-f0-9]{16}$ ]] || { echo 'Invalid model version in model-metrics.json.' >&2; exit 2; }
fi

for component in frontend backend model; do
    gzip -dc -- "$artifact_dir/$component.tar.gz" | sudo -n "$node" import
done

# Close admission and drain accepted jobs BEFORE changing the GitOps commit.
# If closing or draining times out, reopen safely and keep HEAD unchanged.
sudo -n "$node" gate close "$run_id"
if ! sudo -n "$node" gate wait "$run_id"; then
    echo 'Drain timed out before commit; reopening gate and aborting release.' >&2
    sudo -n "$node" gate open "$run_id" || echo "RECOVERY NEEDED: run gate open $run_id manually" >&2
    exit 1
fi

mkdir -p "$gitops/ops/k8s"
rsync -a --delete "$manifests/" "$gitops/ops/k8s/"
fault=()
if [[ $simulate_fault == true ]]; then fault=(fault); fi
EIGHTD_RELEASE_ARTIFACT_DIR="$artifact_dir" \
    node ops/scripts/set-release.mjs "$gitops/ops/k8s/kustomization.yaml" "${images[@]}" "${fault[@]}"
git -C "$gitops" add ops/k8s
if git -C "$gitops" diff --cached --quiet; then
    sudo -n "$node" gate open "$run_id"
    printf 'Verified revision already deployed: %s\n' "$old_revision"
    exit 0
fi

git -C "$gitops" -c user.name='NT548 release' -c user.email='nt548-release@eightd.local' \
    commit -m "Deploy $source_commit" "${manifest_source[@]}"
candidate=$(git -C "$gitops" rev-parse HEAD)
candidate_model=$(read_gitops_model_version "$candidate" || true)
[[ -n $candidate_model ]] || candidate_model=$new_model

smoke_log=$(mktemp)
trap 'rm -f -- "$smoke_log"' EXIT
build_verify_args "$candidate" "$candidate_model"
if sudo -n "$node" verify "${verify_args[@]}" 2>&1 | tee "$smoke_log"; then
    if [[ $simulate_fault == true ]]; then
        echo 'The fault exercise unexpectedly passed.' >&2
    else
        sudo -n "$node" gate open "$run_id"
        printf 'Deployed and verified %s\n' "$candidate"
        exit 0
    fi
fi

# After commit, keep the gate closed unless HEAD is exactly the candidate we pushed
# and rollback verification against the old revision (and old model) succeeds.
if [[ -z $old_revision || $(git -C "$gitops" rev-parse HEAD) != "$candidate" ]]; then
    echo "No safe automatic rollback is available for this revision. Gate remains closed for run '$run_id'." >&2
    exit 1
fi
started=$(date +%s)
started_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)
git -C "$gitops" -c user.name='NT548 release' -c user.email='nt548-release@eightd.local' revert --no-edit "$candidate"
restored=$(git -C "$gitops" rev-parse HEAD)
restored_model=${old_model:-}
build_verify_args "$restored" "$restored_model"
sudo -n "$node" verify "${verify_args[@]}"
elapsed=$(( $(date +%s) - started ))
ended_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)
sudo -n "$node" gate open "$run_id"
printf 'Rollback recovered %s in %s seconds (%s -> %s)\n' "$restored" "$elapsed" "$started_utc" "$ended_utc"
if [[ $simulate_fault == true ]] && grep -Fq 'returned HTTP 503' "$smoke_log"; then
    echo 'Controlled HTTP 503 failure and recovery verified.'
    exit 0
fi
exit 1
