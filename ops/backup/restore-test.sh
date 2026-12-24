#!/usr/bin/env bash
set -euo pipefail

# NT548 B2: Isolated PostgreSQL 16 restore verification.
# Always verifies SHA-256 against metadata.json BEFORE connecting to the target
# database. Never passes --clean and refuses non-restore database names.

umask 077

run_id="${RESTORE_RUN_ID:-}"
target_db="${RESTORE_TARGET_DB:-}"
source_dir="${RESTORE_SOURCE_DIR:-}"
target_container="${RESTORE_TARGET_CONTAINER:-}"
out_dir="${RESTORE_OUT_DIR:-}"
s3_uri="${RESTORE_S3_URI:-}"
pg_image="${RESTORE_PG_IMAGE:-pgvector/pgvector:0.8.2-pg16}"
db_user="${RESTORE_DB_USER:-eightd}"
spawn_container="${RESTORE_SPAWN_CONTAINER:-false}"
keep_container="${RESTORE_KEEP_CONTAINER:-false}"
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
fp_sql="${RESTORE_FINGERPRINT_SQL:-$repo_root/ops/backup/fingerprint.sql}"
target_seconds=600

fail() {
    printf 'ERROR: %s\n' "$1" >&2
    exit 1
}

[[ "$run_id" =~ ^[a-zA-Z0-9._-]{1,64}$ ]] || fail "RESTORE_RUN_ID must match ^[a-zA-Z0-9._-]{1,64}$"
[[ "$target_db" =~ ^eightd_restore_[a-z0-9_]{1,48}$ ]] || fail "RESTORE_TARGET_DB must start with eightd_restore_ (got '$target_db')"
[[ "$target_db" != "eightd_demo" && "$target_db" != "postgres" ]] || fail "Refusing to restore into protected DB '$target_db'"
[[ -n "$source_dir" ]] || fail "RESTORE_SOURCE_DIR is required"
[[ "$target_container" =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]{1,63}$ ]] || fail "Invalid RESTORE_TARGET_CONTAINER name"
[[ -n "$out_dir" ]] || fail "RESTORE_OUT_DIR is required"

mkdir -p "$source_dir" "$out_dir"
chmod 700 "$out_dir"

started_epoch="$(date +%s)"
started_utc="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

if [[ -n "$s3_uri" ]]; then
    [[ "$s3_uri" == s3://* ]] || fail "RESTORE_S3_URI must be an s3:// prefix"
    [[ "$s3_uri" != */backup.dump && "$s3_uri" != */metadata.json ]] || fail "RESTORE_S3_URI must be a prefix directory, not a file path"
    if [[ -n "$(ls -A "$source_dir" 2>/dev/null || true)" ]]; then
        fail "RESTORE_SOURCE_DIR must be empty when downloading from RESTORE_S3_URI"
    fi
    aws s3 cp "${s3_uri%/}/backup.dump" "$source_dir/backup.dump" --only-show-errors || fail "Failed downloading backup.dump from S3"
    aws s3 cp "${s3_uri%/}/metadata.json" "$source_dir/metadata.json" --only-show-errors || fail "Failed downloading metadata.json from S3"
fi

dump_path="$source_dir/backup.dump"
meta_path="$source_dir/metadata.json"

[[ -s "$dump_path" ]] || fail "Missing or empty dump file: $dump_path"
[[ -s "$meta_path" ]] || fail "Missing or empty metadata file: $meta_path"

# Parse expected SHA-256, snapshot timestamp and fingerprint without trusting external code.
meta_read() {
    local field=$1
    sed -nE "s/.*\"${field}\"[[:space:]]*:[[:space:]]*\"([^\"]+)\".*/\1/p" "$meta_path" | head -n 1
}

expected_sha="$(meta_read sha256)"
snapshot_at="$(meta_read createdAt)"
[[ "$expected_sha" =~ ^[a-f0-9]{64}$ ]] || fail "metadata.json has invalid sha256"

actual_sha="$(sha256sum "$dump_path" | awk '{print $1}')"
if [[ "$actual_sha" != "$expected_sha" ]]; then
    fail "Dump SHA-256 mismatch before touching target DB (expected $expected_sha, got $actual_sha)"
fi

if [[ -f "$source_dir/fingerprint.json" ]]; then
    expected_fp="$(tr -d '\r\n' <"$source_dir/fingerprint.json")"
else
    expected_fp="$(tr -d '\r\n' <"$meta_path" | sed -nE 's/.*"fingerprint"[[:space:]]*:[[:space:]]*(\{[^}]+\}).*/\1/p')"
fi
[[ -n "$expected_fp" ]] || fail "Expected fingerprint missing from source directory"

created_container_id=""
cleanup_container() {
    # Remove ONLY the container ID actually created by this invocation (never by name).
    if [[ -n "$created_container_id" && "$keep_container" != "true" ]]; then
        docker rm -f "$created_container_id" >/dev/null 2>&1 || true
    fi
}
trap cleanup_container EXIT

if [[ "$spawn_container" == "true" ]]; then
    existing_name="$(docker ps -a --filter "name=^/${target_container}$" --format '{{.Names}}' 2>/dev/null | tr -d '\r' || true)"
    if [[ -n "$existing_name" ]]; then
        fail "Container '$target_container' already exists; refusing to overwrite or remove it"
    fi
    restore_pw="$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
    created_container_id="$(docker run -d --name "$target_container" \
        -e POSTGRES_USER="$db_user" \
        -e POSTGRES_PASSWORD="$restore_pw" \
        -e POSTGRES_DB=postgres \
        "$pg_image" | tr -d '\r\n')" || fail "Failed to start isolated restore container"
    [[ -n "$created_container_id" ]] || fail "docker run did not return a container ID"
    ready=0
    for _ in $(seq 1 40); do
        if docker exec "$created_container_id" pg_isready -U "$db_user" -d postgres >/dev/null 2>&1; then
            ready=1
            break
        fi
        sleep 2
    done
    [[ "$ready" -eq 1 ]] || fail "Isolated restore PostgreSQL container did not become ready"
    target_container="$created_container_id"
fi

exists="$(docker exec "$target_container" psql -X -U "$db_user" -d postgres -At -v ON_ERROR_STOP=1 -c "SELECT 1 FROM pg_database WHERE datname = '$target_db';" | tr -d '\r')"
[[ -z "$exists" ]] || fail "Target database '$target_db' already exists"

avail_ext="$(docker exec "$target_container" psql -X -U "$db_user" -d postgres -At -v ON_ERROR_STOP=1 -c "SELECT string_agg(name, ',' ORDER BY name) FROM pg_available_extensions WHERE name IN ('vector', 'pg_trgm', 'uuid-ossp');" | tr -d '\r')"
for required in pg_trgm uuid-ossp vector; do
    [[ ",$avail_ext," == *",$required,"* ]] || fail "Required extension '$required' is unavailable on target PostgreSQL"
done

docker exec "$target_container" psql -X -U "$db_user" -d postgres -v ON_ERROR_STOP=1 -c "CREATE DATABASE \"$target_db\";" >/dev/null
for ext in vector '"uuid-ossp"' pg_trgm; do
    docker exec "$target_container" psql -X -U "$db_user" -d "$target_db" -v ON_ERROR_STOP=1 -c "CREATE EXTENSION IF NOT EXISTS $ext;" >/dev/null
done

# Never pass --clean; restore exclusively into the freshly created empty DB.
docker exec -i "$target_container" pg_restore \
    --exit-on-error --no-owner --no-acl \
    -U "$db_user" -d "$target_db" <"$dump_path" || fail "pg_restore failed"

if [[ -f "$fp_sql" ]]; then
    actual_fp="$(docker exec -i "$target_container" psql -X -U "$db_user" -d "$target_db" -At -v ON_ERROR_STOP=1 <"$fp_sql" | tr -d '\r')"
else
    actual_fp="$(docker exec "$target_container" psql -X -U "$db_user" -d "$target_db" -At -v ON_ERROR_STOP=1 -c "SELECT json_build_object('reports', (SELECT count(*) FROM cnma_proresolve_reports), 'disciplines', (SELECT count(*) FROM cnma_proresolve_disciplines), 'reviewEvents', (SELECT count(*) FROM cnma_proresolve_reviewevents), 'digest', 'missing-sql')::text;" | tr -d '\r')"
fi

ended_epoch="$(date +%s)"
ended_utc="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
duration_s="$(( ended_epoch - started_epoch ))"
matched=false
if [[ "$actual_fp" == "$expected_fp" ]]; then
    matched=true
fi

cat >"$out_dir/restore-result.json" <<EOF
{
  "runId": "$run_id",
  "targetDb": "$target_db",
  "startedAt": "$started_utc",
  "endedAt": "$ended_utc",
  "durationSeconds": $duration_s,
  "targetSeconds": $target_seconds,
  "snapshotCreatedAt": "$snapshot_at",
  "s3Source": "$s3_uri",
  "sha256": "$actual_sha",
  "sha256Verified": true,
  "matched": $matched,
  "expectedFingerprint": $expected_fp,
  "actualFingerprint": $actual_fp,
  "rpoNote": "Manual backup only; periodic RPO cannot be claimed without scheduled backups."
}
EOF
chmod 600 "$out_dir/restore-result.json"

if [[ "$matched" != "true" ]]; then
    fail "Restored database fingerprint mismatch (see $out_dir/restore-result.json)"
fi

printf 'Restore verified: targetDb=%s durationSeconds=%d sha256=%s matched=true\n' "$target_db" "$duration_s" "$actual_sha"
