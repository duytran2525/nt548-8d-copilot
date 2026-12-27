#!/usr/bin/env bash
set -euo pipefail

# NT548 R2 administrative gate helper (node-local or test Compose mode).
# Never exposed over HTTP/Nginx. Uses fixed SQL with psql variables to avoid
# SQL injection and holds the row lock only for the brief state transition
# (never during the drain polling loop).
#
# Usage:
#   academy-gate.sh close <run-id>
#   academy-gate.sh wait  <run-id> [timeout-seconds]
#   academy-gate.sh open  <run-id>
#   academy-gate.sh fail  <run-id> <report-id>   (only after the Pod analyzing it is gone)
#   academy-gate.sh status

cmd="${1:-}"
run_id="${2:-}"
timeout_arg="${3:-180}"

mode="${GATE_MODE:-k8s}"
k8s_bin="${GATE_KUBECTL:-/usr/local/bin/k3s kubectl}"
namespace="${GATE_NAMESPACE:-eightd-demo}"
pod="${GATE_POD:-postgres-0}"
db_user="${GATE_DB_USER:-eightd}"
db_name="${GATE_DB_NAME:-eightd_demo}"
poll_seconds="${GATE_POLL_SECONDS:-2}"
compose_project="${GATE_COMPOSE_PROJECT:-}"
compose_env="${GATE_COMPOSE_ENV:-.env.nt548.local}"
compose_file="${GATE_COMPOSE_FILE:-compose.nt548.yml}"

fail() {
    printf 'ERROR: %s\n' "$1" >&2
    exit 1
}

validate_run_id() {
    [[ "$1" =~ ^[a-zA-Z0-9._-]{1,64}$ ]] || fail "Invalid run-id"
}

run_psql() {
    if [[ "$mode" == "k8s" ]]; then
        [[ "$namespace" == "eightd-demo" ]] || fail "Refusing gate action outside namespace eightd-demo"
        # shellcheck disable=SC2086
        $k8s_bin -n "$namespace" exec -i "$pod" -- psql -X -U "$db_user" -d "$db_name" -At -v ON_ERROR_STOP=1 "$@"
    elif [[ "$mode" == "compose" ]]; then
        local args=(-f "$compose_file")
        [[ -n "$compose_project" ]] && args=(-p "$compose_project" "${args[@]}")
        [[ -f "$compose_env" ]] && args=(--env-file "$compose_env" "${args[@]}")
        docker compose "${args[@]}" exec -T postgres psql -X -U "$db_user" -d "$db_name" -At -v ON_ERROR_STOP=1 "$@"
    else
        fail "GATE_MODE must be k8s or compose"
    fi
}

case "$cmd" in
    status)
        [[ $# -eq 1 ]] || fail "Usage: $0 status"
        out="$(run_psql <<'SQL' | tr -d '\r'
SELECT json_build_object(
    'closed', closed,
    'ownerRun', owner_run,
    'closedAt', closed_at,
    'analyzingCount', (SELECT count(*) FROM cnma_proresolve_reports WHERE status = 'Analyzing')
)::text
FROM nt548_release_gate
WHERE id = 1;
SQL
)"
        [[ -n "$out" ]] || fail "Release gate row (id=1) is missing"
        printf '%s\n' "$out"
        ;;
    close)
        [[ $# -eq 2 ]] || fail "Usage: $0 close <run-id>"
        validate_run_id "$run_id"
        out="$(run_psql -v run_id="$run_id" <<'SQL' | tr -d '\r'
BEGIN;
SELECT set_config('nt548.run_id', :'run_id', true);
DO $$
DECLARE
    v_closed boolean;
    v_owner varchar(64);
    v_req varchar(64) := current_setting('nt548.run_id');
BEGIN
    SELECT closed, owner_run INTO STRICT v_closed, v_owner
    FROM nt548_release_gate
    WHERE id = 1
    FOR UPDATE;
    IF v_closed AND v_owner IS DISTINCT FROM v_req THEN
        RAISE EXCEPTION 'Release gate already closed by another run: %', COALESCE(v_owner, '<none>');
    END IF;
    UPDATE nt548_release_gate
    SET closed = TRUE,
        owner_run = v_req,
        closed_at = CASE WHEN v_closed THEN closed_at ELSE NOW() END
    WHERE id = 1;
END $$;
COMMIT;
SELECT 'closed:' || owner_run FROM nt548_release_gate WHERE id = 1;
SQL
)" || {
            # Fallback using psql variable interpolation through set_config inside the same session.
            fail "Could not close release gate (missing row, DB error, or owned by another run)"
        }
        [[ "$out" == *"closed:$run_id"* ]] || fail "Unexpected close result: $out"
        printf '{"status":"closed","ownerRun":"%s"}\n' "$run_id"
        ;;
    wait)
        [[ $# -ge 2 && $# -le 3 ]] || fail "Usage: $0 wait <run-id> [timeout-seconds]"
        validate_run_id "$run_id"
        [[ "$timeout_arg" =~ ^[0-9]+$ && "$timeout_arg" -ge 1 && "$timeout_arg" -le 600 ]] || fail "Invalid drain timeout"
        deadline=$(( $(date +%s) + timeout_arg ))
        while true; do
            state="$(run_psql <<'SQL' | tr -d '\r'
SELECT closed::text || '|' || COALESCE(owner_run, '') || '|' ||
       (SELECT count(*) FROM cnma_proresolve_reports WHERE status = 'Analyzing')::text
FROM nt548_release_gate
WHERE id = 1;
SQL
)"
            [[ -n "$state" ]] || fail "Release gate row (id=1) is missing"
            IFS='|' read -r is_closed owner count <<<"$state"
            [[ "$is_closed" == "true" && "$owner" == "$run_id" ]] || fail "Gate is not closed by run '$run_id' (closed=$is_closed owner=$owner)"
            if [[ "$count" == "0" ]]; then
                printf '{"status":"drained","ownerRun":"%s","analyzingCount":0}\n' "$run_id"
                exit 0
            fi
            if (( $(date +%s) >= deadline )); then
                fail "Timed out waiting for $count analyzing report(s) to finish"
            fi
            sleep "$poll_seconds"
        done
        ;;
    open)
        [[ $# -eq 2 ]] || fail "Usage: $0 open <run-id>"
        validate_run_id "$run_id"
        out="$(run_psql -v run_id="$run_id" <<'SQL' | tr -d '\r'
BEGIN;
SELECT set_config('nt548.run_id', :'run_id', true);
DO $$
DECLARE
    v_closed boolean;
    v_owner varchar(64);
    v_req varchar(64) := current_setting('nt548.run_id');
BEGIN
    SELECT closed, owner_run INTO STRICT v_closed, v_owner
    FROM nt548_release_gate
    WHERE id = 1
    FOR UPDATE;
    IF v_closed AND v_owner IS NOT NULL AND v_owner <> v_req THEN
        RAISE EXCEPTION 'Refusing to open release gate owned by another run: %', v_owner;
    END IF;
    UPDATE nt548_release_gate
    SET closed = FALSE,
        owner_run = NULL,
        closed_at = NULL
    WHERE id = 1;
END $$;
COMMIT;
SELECT 'opened:' || closed::text FROM nt548_release_gate WHERE id = 1;
SQL
)" || fail "Could not open release gate (missing row, DB error, or owned by another run)"
        [[ "$out" == *"opened:false"* ]] || fail "Unexpected open result: $out"
        printf '{"status":"open","releasedBy":"%s"}\n' "$run_id"
        ;;
    fail)
        # Recover one report left in Analyzing by a Pod that died. The gate must be held by this run,
        # and the row must have been untouched for 10 minutes, so a live analysis is never overwritten.
        # The gate row stays locked until the report is updated, so `open` cannot commit in between.
        [[ $# -eq 3 ]] || fail "Usage: $0 fail <run-id> <report-id>"
        validate_run_id "$run_id"
        [[ "$3" =~ ^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$ ]] || fail "Invalid report-id"
        out="$(run_psql -v run_id="$run_id" -v report_id="$3" <<'SQL' | tr -d '\r'
BEGIN;
SELECT 'held:' || owner_run FROM nt548_release_gate
WHERE id = 1 AND closed AND owner_run = :'run_id'
FOR UPDATE;
UPDATE cnma_proresolve_reports
SET status = 'Failed', errormessage = 'Pod stopped during analysis. Run the analysis again.', modifiedat = NOW()
WHERE id = :'report_id' AND status = 'Analyzing' AND modifiedat < NOW() - INTERVAL '10 minutes'
  AND EXISTS (SELECT 1 FROM nt548_release_gate WHERE id = 1 AND closed AND owner_run = :'run_id')
RETURNING 'failed:' || id;
COMMIT;
SQL
)" || fail "Could not update the report"
        [[ "$out" == *"failed:$3"* ]] || fail "Nothing changed: the gate is not held by '$run_id', or the report is not a stale Analyzing row"
        printf '{"status":"failed","reportId":"%s"}\n' "$3"
        ;;
    *)
        fail "Usage: $0 {status|close|wait|open|fail} [run-id] [timeout-seconds|report-id]"
        ;;
esac
