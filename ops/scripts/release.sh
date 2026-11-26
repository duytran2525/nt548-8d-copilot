#!/usr/bin/env bash
set -euo pipefail

: "${GITOPS_BRANCH:?Expected the dedicated GitOps branch}"
: "${AWS_REGION:?Expected a region}"
: "${NODE_ID:?Expected the demo instance ID}"
: "${SMOKE_DOCUMENT:?Expected the scoped SSM document}"
: "${IMAGE_FRONTEND:?Expected an immutable frontend image}"
: "${IMAGE_BACKEND:?Expected an immutable backend image}"
: "${IMAGE_MODEL:?Expected an immutable model image}"

git fetch origin "$GITOPS_BRANCH"
old_revision=$(git rev-parse FETCH_HEAD)
root=$PWD
checkout=$(mktemp -d)
git worktree add --detach "$checkout" "$old_revision"
trap 'git worktree remove --force "$checkout"' EXIT

run_smoke() {
    local revision=$1 request_id result state
    request_id=$(aws ssm send-command --instance-ids "$NODE_ID" --document-name "$SMOKE_DOCUMENT" \
        --parameters "ExpectedRevision=$revision" --query Command.CommandId --output text) || return 1
    for _ in $(seq 1 88); do
        if result=$(aws ssm get-command-invocation --command-id "$request_id" --instance-id "$NODE_ID" \
            --query '{status:Status,output:StandardOutputContent,error:StandardErrorContent}' 2>/dev/null); then
            state=$(jq -r '.status' <<< "$result")
            case "$state" in
                Success) jq -r '.output' <<< "$result"; return 0 ;;
                Failed|Cancelled|TimedOut|Cancelling) jq -r '.output, .error' <<< "$result"; return 1 ;;
            esac
        fi
        sleep 5
    done
    echo "SSM did not report a successful smoke check in time" >&2
    return 1
}

# Confirm the state we would revert to before changing Git.
run_smoke "$old_revision"
cd "$checkout"
git config user.name '8D release workflow'
git config user.email '41898282+github-actions[bot]@users.noreply.github.com'
git restore --source "$GITHUB_SHA" --staged --worktree -- ops/k8s
fault=()
if [[ "${SIMULATE_FAULT:-false}" == true ]]; then fault=(fault); fi
node "$root/ops/scripts/set-release.mjs" ops/k8s/kustomization.yaml \
    "$IMAGE_FRONTEND" "$IMAGE_BACKEND" "$IMAGE_MODEL" "${fault[@]}"
git add ops/k8s
if git diff --cached --quiet; then
    echo "These images are already the verified release."
    cd "$root"
    exit 0
fi
git commit -m "Deploy 8D release $GITHUB_SHA"
deployed=$(git rev-parse HEAD)
git push origin "HEAD:refs/heads/$GITOPS_BRANCH"

if run_smoke "$deployed"; then
    cd "$root"
    exit 0
fi

failed_at=$(date +%s)
git fetch origin "$GITOPS_BRANCH"
if [[ $(git rev-parse FETCH_HEAD) != "$deployed" ]]; then
    echo "GitOps revision changed during verification. Investigate before reverting." >&2
    cd "$root"
    exit 1
fi
git revert --no-edit "$deployed"
rollback=$(git rev-parse HEAD)
git push origin "HEAD:refs/heads/$GITOPS_BRANCH"
if run_smoke "$rollback"; then
    echo "Recovered in $(( $(date +%s) - failed_at )) seconds. Restored $rollback."
else
    echo "Rollback was committed but recovery verification failed." >&2
fi
cd "$root"
exit 1
