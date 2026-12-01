#!/usr/bin/env bash
set -euo pipefail

artifact_dir=${1:?Expected the directory containing verified images}
gitops=/srv/eightd/gitops
node=/usr/local/lib/eightd/academy-node
source_commit=${GITHUB_SHA:?Expected the source revision}
simulate_fault=${SIMULATE_FAULT:-false}
manifests=${GITOPS_MANIFESTS:-ops/k8s}
[[ $source_commit =~ ^[a-f0-9]{40}$ ]] || exit 2
[[ -f $manifests/kustomization.yaml ]] || { echo 'Missing GitOps kustomization.' >&2; exit 2; }
manifest_source=()
if [[ -n ${GITOPS_MANIFESTS:-} ]]; then
    manifest_revision=$(git -C "$manifests" rev-parse HEAD)
    manifest_source=(-m "GitOps-Source: $manifest_revision")
fi

exec 9>"$gitops/.git/eightd-release.lock"
flock -n 9

old_revision=$(git -C "$gitops" rev-parse --verify HEAD 2>/dev/null || true)
if [[ -n $old_revision ]]; then
    sudo -n "$node" verify "$old_revision"
elif [[ $simulate_fault == true ]]; then
    echo 'Establish a good revision before the rollback exercise.' >&2
    exit 1
fi

mapfile -t images < "$artifact_dir/images.txt"
[[ ${#images[@]} -eq 3 && ${images[0]} =~ ^eightd-frontend:verified-[a-f0-9]{12}$ \
   && ${images[1]} =~ ^eightd-backend:verified-[a-f0-9]{12}$ \
   && ${images[2]} =~ ^eightd-model:verified-[a-f0-9]{12}$ ]] || exit 2
for component in frontend backend model; do
    gzip -dc -- "$artifact_dir/$component.tar.gz" | sudo -n "$node" import
done

mkdir -p "$gitops/ops/k8s"
rsync -a --delete "$manifests/" "$gitops/ops/k8s/"
fault=()
if [[ $simulate_fault == true ]]; then fault=(fault); fi
node ops/scripts/set-release.mjs "$gitops/ops/k8s/kustomization.yaml" "${images[@]}" "${fault[@]}"
git -C "$gitops" add ops/k8s
if git -C "$gitops" diff --cached --quiet; then
    printf 'Verified revision already deployed: %s\n' "$old_revision"
    exit 0
fi
git -C "$gitops" -c user.name='NT548 release' -c user.email='nt548-release@eightd.local' \
    commit -m "Deploy $source_commit" "${manifest_source[@]}"
candidate=$(git -C "$gitops" rev-parse HEAD)

smoke_log=$(mktemp)
trap 'rm -f -- "$smoke_log"' EXIT
if sudo -n "$node" verify "$candidate" 2>&1 | tee "$smoke_log"; then
    if [[ $simulate_fault == true ]]; then
        echo 'The fault exercise unexpectedly passed.' >&2
    else
        printf 'Deployed and verified %s\n' "$candidate"
        exit 0
    fi
fi

if [[ -z $old_revision || $(git -C "$gitops" rev-parse HEAD) != "$candidate" ]]; then
    echo 'No safe automatic rollback is available for this revision.' >&2
    exit 1
fi
started=$(date +%s)
git -C "$gitops" -c user.name='NT548 release' -c user.email='nt548-release@eightd.local' revert --no-edit "$candidate"
restored=$(git -C "$gitops" rev-parse HEAD)
sudo -n "$node" verify "$restored"
printf 'Rollback recovered %s in %s seconds\n' "$restored" "$(( $(date +%s) - started ))"
if [[ $simulate_fault == true ]] && grep -Fq 'returned HTTP 503' "$smoke_log"; then
    echo 'Controlled HTTP 503 failure and recovery verified.'
    exit 0
fi
exit 1
