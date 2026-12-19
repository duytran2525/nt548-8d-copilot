#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
restore_script="${RESTORE_SCRIPT:-$repo_root/ops/backup/restore-test.sh}"

tmpdir="$(mktemp -d)"
trap 'rm -rf "$tmpdir"' EXIT

passed=0
failed=0

assert_fails() {
    local name=$1
    shift
    if "$@" >"$tmpdir/out.log" 2>"$tmpdir/err.log"; then
        printf 'FAIL [%s]: expected non-zero exit code\n' "$name" >&2
        cat "$tmpdir/out.log" "$tmpdir/err.log" >&2
        failed=$((failed + 1))
    else
        printf 'PASS [%s]\n' "$name"
        passed=$((passed + 1))
    fi
}

assert_succeeds() {
    local name=$1
    shift
    if "$@" >"$tmpdir/out.log" 2>"$tmpdir/err.log"; then
        printf 'PASS [%s]\n' "$name"
        passed=$((passed + 1))
    else
        printf 'FAIL [%s]: expected exit 0\n' "$name" >&2
        cat "$tmpdir/out.log" "$tmpdir/err.log" >&2
        failed=$((failed + 1))
    fi
}

if [[ ! -x "$restore_script" && ! -f "$restore_script" ]]; then
    printf 'FAIL [exists]: restore script missing at %s\n' "$restore_script" >&2
    exit 1
fi

mock_bin="$tmpdir/bin"
mkdir -p "$mock_bin"
work="$tmpdir/work"
mkdir -p "$work"

dump_file="$work/backup.dump"
printf 'MOCK_PG_DUMP_CONTENT_V1' >"$dump_file"
good_sha="$(sha256sum "$dump_file" | awk '{print $1}')"
fp_json='{"reports":1,"disciplines":8,"reviewEvents":1,"digest":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}'
printf '%s\n' "$fp_json" >"$work/fingerprint.json"

cat >"$work/metadata.json" <<EOF
{
  "runId": "bkp-001",
  "createdAt": "2026-12-19T16:00:00Z",
  "appSha": "0123456789abcdef0123456789abcdef01234567",
  "dbName": "eightd_demo",
  "dbMajor": "16",
  "extensions": ["pg_trgm", "uuid-ossp", "vector"],
  "sha256": "$good_sha",
  "fingerprint": $fp_json
}
EOF

# Mock docker CLI so dry-run tests never touch a real container.
cat >"$mock_bin/docker" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
args="$*"
if [[ "$args" == *"pg_isready"* ]]; then
    exit 0
fi
if [[ "$args" == *"--clean"* ]]; then
    echo "FORBIDDEN --clean flag detected" >&2
    exit 99
fi
if [[ "$args" == *"psql"* ]]; then
    if [[ "$args" == *"pg_database"* ]]; then
        if [[ "${MOCK_DB_EXISTS:-0}" == "1" ]]; then
            echo "1"
        fi
        exit 0
    fi
    if [[ "$args" == *"pg_available_extensions"* ]]; then
        if [[ "${MOCK_NO_PGVECTOR:-0}" == "1" ]]; then
            echo "pg_trgm"
        else
            echo "pg_trgm,uuid-ossp,vector"
        fi
        exit 0
    fi
    if [[ "$args" == *"CREATE DATABASE"* || "$args" == *"CREATE EXTENSION"* ]]; then
        exit 0
    fi
    if [[ "${MOCK_FP_MISMATCH:-0}" == "1" ]]; then
        echo '{"reports":1,"disciplines":7,"reviewEvents":1,"digest":"cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"}'
    else
        echo '{"reports":1,"disciplines":8,"reviewEvents":1,"digest":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}'
    fi
    exit 0
fi
if [[ "$args" == *"pg_restore"* ]]; then
    cat >/dev/null || true
    exit 0
fi
if [[ "$args" == *"run -d"* ]]; then
    echo "mock-container-id"
    exit 0
fi
if [[ "$args" == *"rm -f"* || "$args" == *"stop"* ]]; then
    exit 0
fi
echo "mock docker handled: $1" >/dev/null
exit 0
EOF
chmod +x "$mock_bin/docker"

run_restore() {
    env -i PATH="$mock_bin:$PATH" HOME="$tmpdir" \
        "$@" \
        bash "$restore_script"
}

# 1. Target pointing to production/demo DB name must fail
assert_fails "reject-source-db-name" run_restore \
    RESTORE_RUN_ID=r001 \
    RESTORE_TARGET_DB=eightd_demo \
    RESTORE_SOURCE_DIR="$work" \
    RESTORE_TARGET_CONTAINER=eightd-restore-r001 \
    RESTORE_OUT_DIR="$tmpdir/out-1"

# 2. Invalid target DB prefix must fail
assert_fails "reject-invalid-db-name" run_restore \
    RESTORE_RUN_ID=r001 \
    RESTORE_TARGET_DB=postgres \
    RESTORE_SOURCE_DIR="$work" \
    RESTORE_TARGET_CONTAINER=eightd-restore-r001 \
    RESTORE_OUT_DIR="$tmpdir/out-2"

# 3. Missing dump file must fail
missing_dir="$tmpdir/missing"
mkdir -p "$missing_dir"
cp "$work/metadata.json" "$missing_dir/metadata.json"
assert_fails "reject-missing-dump" run_restore \
    RESTORE_RUN_ID=r001 \
    RESTORE_TARGET_DB=eightd_restore_r001 \
    RESTORE_SOURCE_DIR="$missing_dir" \
    RESTORE_TARGET_CONTAINER=eightd-restore-r001 \
    RESTORE_OUT_DIR="$tmpdir/out-3"

# 4. Corrupted dump (SHA-256 mismatch) must fail before connecting to target DB
corrupt_dir="$tmpdir/corrupt"
mkdir -p "$corrupt_dir"
cp "$work/metadata.json" "$corrupt_dir/metadata.json"
printf 'CORRUPTED_BYTES' >"$corrupt_dir/backup.dump"
assert_fails "reject-corrupt-dump" run_restore \
    RESTORE_RUN_ID=r001 \
    RESTORE_TARGET_DB=eightd_restore_r001 \
    RESTORE_SOURCE_DIR="$corrupt_dir" \
    RESTORE_TARGET_CONTAINER=eightd-restore-r001 \
    RESTORE_OUT_DIR="$tmpdir/out-4"

# 5. Existing target DB must fail
assert_fails "reject-existing-target-db" run_restore \
    RESTORE_RUN_ID=r001 \
    RESTORE_TARGET_DB=eightd_restore_r001 \
    RESTORE_SOURCE_DIR="$work" \
    RESTORE_TARGET_CONTAINER=eightd-restore-r001 \
    RESTORE_OUT_DIR="$tmpdir/out-5" \
    MOCK_DB_EXISTS=1

# 6. Missing pgvector extension must fail
assert_fails "reject-missing-pgvector" run_restore \
    RESTORE_RUN_ID=r001 \
    RESTORE_TARGET_DB=eightd_restore_r001 \
    RESTORE_SOURCE_DIR="$work" \
    RESTORE_TARGET_CONTAINER=eightd-restore-r001 \
    RESTORE_OUT_DIR="$tmpdir/out-6" \
    MOCK_NO_PGVECTOR=1

# 7. Fingerprint mismatch after restore must fail
assert_fails "reject-fingerprint-mismatch" run_restore \
    RESTORE_RUN_ID=r001 \
    RESTORE_TARGET_DB=eightd_restore_r001 \
    RESTORE_SOURCE_DIR="$work" \
    RESTORE_TARGET_CONTAINER=eightd-restore-r001 \
    RESTORE_OUT_DIR="$tmpdir/out-7" \
    MOCK_FP_MISMATCH=1

# 8. Happy path succeeds and writes restore-result.json
assert_succeeds "happy-path-local-restore" run_restore \
    RESTORE_RUN_ID=r001 \
    RESTORE_TARGET_DB=eightd_restore_r001 \
    RESTORE_SOURCE_DIR="$work" \
    RESTORE_TARGET_CONTAINER=eightd-restore-r001 \
    RESTORE_OUT_DIR="$tmpdir/out-ok"

if [[ -f "$tmpdir/out-ok/restore-result.json" ]]; then
    grep -q '"matched": true' "$tmpdir/out-ok/restore-result.json" || { printf 'FAIL [restore-result-matched]\n' >&2; failed=$((failed + 1)); }
fi

printf 'Summary: %d passed, %d failed\n' "$passed" "$failed"
[[ "$failed" -eq 0 ]]
