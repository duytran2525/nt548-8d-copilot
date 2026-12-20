#!/usr/bin/env bash
set -euo pipefail

# NT548 B1: Verifiable PostgreSQL 16 backup for the isolated 8D Copilot demo.
# Supports BACKUP_MODE=k8s (kubectl exec into postgres-0) or BACKUP_MODE=compose
# (docker compose exec postgres). Uploads to private, encrypted S3 when BACKUP_BUCKET
# is configured and BACKUP_SKIP_S3 != true, then reads back and verifies SHA-256.

umask 077

mode="${BACKUP_MODE:-k8s}"
namespace="${BACKUP_NAMESPACE:-eightd-demo}"
pod="${BACKUP_POD:-postgres-0}"
db_user="${BACKUP_DB_USER:-eightd}"
db_name="${BACKUP_DB_NAME:-eightd_demo}"
bucket="${BACKUP_BUCKET:-}"
skip_s3="${BACKUP_SKIP_S3:-false}"
run_id="${BACKUP_RUN_ID:-}"
app_sha="${BACKUP_APP_SHA:-}"
out_dir="${BACKUP_OUT_DIR:-}"
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
fp_sql="${BACKUP_FINGERPRINT_SQL:-$repo_root/ops/backup/fingerprint.sql}"
compose_project="${BACKUP_COMPOSE_PROJECT:-}"
compose_env="${BACKUP_COMPOSE_ENV:-$repo_root/.env.nt548.local}"
compose_file="${BACKUP_COMPOSE_FILE:-$repo_root/compose.nt548.yml}"

fail() {
    printf 'ERROR: %s\n' "$1" >&2
    exit 1
}

[[ "$mode" == "k8s" || "$mode" == "compose" ]] || fail "BACKUP_MODE must be k8s or compose"
[[ "$namespace" == "eightd-demo" ]] || fail "Refusing backup outside namespace eightd-demo (got '$namespace')"
[[ "$run_id" =~ ^[a-zA-Z0-9._-]{1,64}$ ]] || fail "BACKUP_RUN_ID must match ^[a-zA-Z0-9._-]{1,64}$"
[[ "$app_sha" =~ ^[a-f0-9]{40}$ ]] || fail "BACKUP_APP_SHA must be a 40-char lowercase Git SHA"
[[ -n "$out_dir" ]] || fail "BACKUP_OUT_DIR is required"
if [[ "$skip_s3" != "true" ]]; then
    [[ -n "$bucket" ]] || fail "BACKUP_BUCKET is required unless BACKUP_SKIP_S3=true"
    [[ "$bucket" =~ ^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$ ]] || fail "Invalid S3 bucket name"
fi

mkdir -p "$out_dir"
chmod 700 "$out_dir"
created_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
prefix_ts="$(date -u +%Y%m%dT%H%M%SZ)"
s3_prefix="nt548/8d/${prefix_ts}-${run_id}"
dump_path="$out_dir/backup.dump"
meta_path="$out_dir/metadata.json"
readback_path="$out_dir/readback.dump"

db_exec() {
    if [[ "$mode" == "k8s" ]]; then
        kubectl -n "$namespace" exec -i "$pod" -- "$@"
    else
        local args=(-f "$compose_file")
        [[ -n "$compose_project" ]] && args=(-p "$compose_project" "${args[@]}")
        [[ -f "$compose_env" ]] && args=(--env-file "$compose_env" "${args[@]}")
        docker compose "${args[@]}" exec -T postgres "$@"
    fi
}

query_scalar() {
    local sql=$1
    db_exec psql -X -U "$db_user" -d "$db_name" -At -v ON_ERROR_STOP=1 -c "$sql" | tr -d '\r'
}

query_fingerprint() {
    if [[ -f "$fp_sql" ]]; then
        db_exec psql -X -U "$db_user" -d "$db_name" -At -v ON_ERROR_STOP=1 <"$fp_sql" | tr -d '\r'
    else
        # Fallback used only when fingerprint.sql is absent in dry-run fixtures.
        query_scalar "SELECT json_build_object('reports', (SELECT count(*) FROM cnma_proresolve_reports), 'disciplines', (SELECT count(*) FROM cnma_proresolve_disciplines), 'reviewEvents', (SELECT count(*) FROM cnma_proresolve_reviewevents), 'digest', 'missing-sql')::text;"
    fi
}

if [[ "$mode" == "k8s" ]]; then
    ctx="$(kubectl config current-context 2>/dev/null || true)"
    [[ -n "$ctx" ]] || fail "kubectl current-context is empty"
fi

# Verify S3 privacy and encryption before taking/uploading any dump.
if [[ "$skip_s3" != "true" ]]; then
    pab="$(aws s3api get-public-access-block --bucket "$bucket" 2>/dev/null)" || fail "Cannot inspect S3 Block Public Access for $bucket"
    for flag in BlockPublicAcls IgnorePublicAcls BlockPublicPolicy RestrictPublicBuckets; do
        printf '%s' "$pab" | grep -Eq "\"$flag\"[[:space:]]*:[[:space:]]*true" || fail "S3 bucket $bucket missing $flag=true"
    done
    enc="$(aws s3api get-bucket-encryption --bucket "$bucket" 2>/dev/null)" || fail "Cannot verify S3 default encryption for $bucket"
    printf '%s' "$enc" | grep -q 'SSEAlgorithm' || fail "S3 bucket $bucket has no default SSE encryption"
fi

server_ver_num="$(query_scalar "SHOW server_version_num;")"
db_major="$(( server_ver_num / 10000 ))"
[[ "$db_major" == "16" ]] || fail "Expected PostgreSQL major version 16, got $db_major"
extensions_csv="$(query_scalar "SELECT string_agg(extname, ',' ORDER BY extname) FROM pg_extension WHERE extname IN ('vector', 'pg_trgm', 'uuid-ossp');")"

fp_before="$(query_fingerprint)"
[[ -n "$fp_before" ]] || fail "Pre-dump fingerprint is empty"

tmp_dump="$out_dir/.backup.dump.tmp"
trap 'rm -f "$tmp_dump"' EXIT
if ! db_exec pg_dump -U "$db_user" -d "$db_name" -Fc --no-owner --no-acl >"$tmp_dump"; then
    fail "pg_dump pipeline failed"
fi
[[ -s "$tmp_dump" ]] || fail "Dump file is empty"
mv -f "$tmp_dump" "$dump_path"
chmod 600 "$dump_path"

# --list can stop at the TOC while kubectl on Windows is still sending data.
# Drain stdin inside the container on both paths, preserving validation errors.
db_exec sh -c '
    status=0
    pg_restore --list || status=$?
    cat >/dev/null || exit 1
    exit "$status"
' <"$dump_path" >/dev/null || fail "pg_restore --list rejected dump"

fp_after="$(query_fingerprint)"
[[ "$fp_before" == "$fp_after" ]] || fail "Database changed during backup window (pre/post fingerprint mismatch)"

sha256="$(sha256sum "$dump_path" | awk '{print $1}')"
[[ "$sha256" =~ ^[a-f0-9]{64}$ ]] || fail "Invalid SHA-256 computed for dump"
size_bytes="$(wc -c <"$dump_path" | tr -d '[:space:]')"

s3_verified=false
s3_uri=""
if [[ "$skip_s3" != "true" ]]; then
    s3_uri="s3://${bucket}/${s3_prefix}/backup.dump"
    aws s3 cp "$dump_path" "$s3_uri" --only-show-errors || fail "Failed uploading dump to $s3_uri"
    aws s3 cp "$s3_uri" "$readback_path" --only-show-errors || fail "Failed downloading readback dump from $s3_uri"
    readback_sha="$(sha256sum "$readback_path" | awk '{print $1}')"
    [[ "$readback_sha" == "$sha256" ]] || fail "S3 readback SHA-256 mismatch (expected $sha256, got $readback_sha)"
    rm -f "$readback_path"
    s3_verified=true
fi

ext_json="$(printf '%s' "$extensions_csv" | awk -F',' '{
    printf "[";
    for (i=1; i<=NF; i++) {
        if ($i == "") continue;
        if (c++) printf ", ";
        printf "\"%s\"", $i;
    }
    printf "]";
}')"

cat >"$meta_path" <<EOF
{
  "runId": "$run_id",
  "createdAt": "$created_at",
  "mode": "$mode",
  "namespace": "$namespace",
  "appSha": "$app_sha",
  "dbName": "$db_name",
  "dbMajor": "$db_major",
  "extensions": $ext_json,
  "sizeBytes": $size_bytes,
  "sha256": "$sha256",
  "s3Uri": "$s3_uri",
  "s3Verified": $s3_verified,
  "fingerprint": $fp_after
}
EOF
chmod 600 "$meta_path"

if [[ "$skip_s3" != "true" ]]; then
    aws s3 cp "$meta_path" "s3://${bucket}/${s3_prefix}/metadata.json" --only-show-errors || fail "Failed uploading metadata.json"
fi

printf '%s\n' "$fp_after" >"$out_dir/fingerprint.json"
chmod 600 "$out_dir/fingerprint.json"
printf 'Backup verified: runId=%s sha256=%s sizeBytes=%s s3Verified=%s\n' "$run_id" "$sha256" "$size_bytes" "$s3_verified"
