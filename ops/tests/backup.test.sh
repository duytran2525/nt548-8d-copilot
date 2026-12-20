#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
backup_script="${BACKUP_SCRIPT:-$repo_root/ops/backup/backup.sh}"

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

# Create fake bin dir with mock kubectl, pg_restore, aws
mock_bin="$tmpdir/bin"
mkdir -p "$mock_bin"
state_dir="$tmpdir/state"
mkdir -p "$state_dir"

cat >"$mock_bin/kubectl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
# Mock kubectl for B1 dry-run tests.
args="$*"
if [[ "${MOCK_KUBECTL_FAIL:-0}" == "1" ]]; then
    echo "simulated kubectl failure" >&2
    exit 1
fi
if [[ "$args" == *"current-context"* ]]; then
    echo "${MOCK_CONTEXT:-kind-eightd-test}"
    exit 0
fi
if [[ "$args" == *"pg_dump"* ]]; then
    if [[ "${MOCK_EMPTY_DUMP:-0}" == "1" ]]; then
        exit 0
    fi
    if [[ "${MOCK_DUMP_PIPE_FAIL:-0}" == "1" ]]; then
        printf 'partial'
        echo "pg_dump failed mid-stream" >&2
        exit 1
    fi
    printf 'MOCK_PG_DUMP_CONTENT_V1'
    exit 0
fi
if [[ "$args" == *"pg_restore --list"* ]]; then
    # Run the actual remote command. A short read leaves kubectl sending stdin.
    while [[ "$1" != -- ]]; do shift; done
    shift
    status=0
    "$@" || status=$?
    if IFS= read -r -n 1; then
        echo "unconsumed archive bytes" >&2
        exit 71
    fi
    printf '%s\n' "$status" >"$MOCK_STATE_DIR/list-status"
    exit "$status"
fi
if [[ "$args" == *"psql"* ]]; then
    if [[ "$args" == *"server_version_num"* ]]; then
        echo "160004"
        exit 0
    fi
    if [[ "$args" == *"pg_extension"* ]]; then
        echo "pg_trgm,uuid-ossp,vector"
        exit 0
    fi
    # Fingerprint output; allow simulating drift between pre and post dump.
    count_file="${MOCK_STATE_DIR}/fp_count"
    n=0
    [[ -f "$count_file" ]] && n=$(cat "$count_file")
    n=$((n + 1))
    echo "$n" >"$count_file"
    if [[ "${MOCK_FP_DRIFT:-0}" == "1" && "$n" -ge 2 ]]; then
        echo '{"reports":2,"disciplines":16,"reviewEvents":1,"digest":"bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"}'
    else
        echo '{"reports":1,"disciplines":8,"reviewEvents":1,"digest":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}'
    fi
    exit 0
fi
echo "unexpected mock kubectl args: $args" >&2
exit 1
EOF

cat >"$mock_bin/pg_restore" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ "$*" == "--list" ]]
# Like a TOC reader, stop before the archive data, even on failure.
IFS= read -r -n 4 header
[[ "$header" == "MOCK" ]]
if [[ "${MOCK_BAD_LIST:-0}" == "1" ]]; then
    echo "pg_restore: invalid archive" >&2
    exit 17
fi
echo "; Mock TOC"
EOF

cat >"$mock_bin/aws" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
sub1="${1:-}"
sub2="${2:-}"
shift 2 || true
if [[ "$sub1" == "s3api" && "$sub2" == "get-public-access-block" ]]; then
    if [[ "${MOCK_S3_PUBLIC:-0}" == "1" ]]; then
        echo '{"PublicAccessBlockConfiguration":{"BlockPublicAcls":false,"IgnorePublicAcls":false,"BlockPublicPolicy":false,"RestrictPublicBuckets":false}}'
    else
        echo '{"PublicAccessBlockConfiguration":{"BlockPublicAcls":true,"IgnorePublicAcls":true,"BlockPublicPolicy":true,"RestrictPublicBuckets":true}}'
    fi
    exit 0
fi
if [[ "$sub1" == "s3api" && "$sub2" == "get-bucket-encryption" ]]; then
    if [[ "${MOCK_S3_NO_ENC:-0}" == "1" ]]; then
        echo "ServerSideEncryptionConfigurationNotFoundError" >&2
        exit 254
    fi
    echo '{"ServerSideEncryptionConfiguration":{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}}'
    exit 0
fi
if [[ "$sub1" == "s3" && "$sub2" == "cp" ]]; then
    src="$1"
    dst="$2"
    if [[ "$dst" == s3://* ]]; then
        key="${dst#s3://}"
        target="$MOCK_STATE_DIR/s3/$key"
        mkdir -p "$(dirname "$target")"
        cp "$src" "$target"
        exit 0
    fi
    if [[ "$src" == s3://* ]]; then
        key="${src#s3://}"
        target="$MOCK_STATE_DIR/s3/$key"
        cp "$target" "$dst"
        if [[ "${MOCK_S3_CORRUPT_READBACK:-0}" == "1" && "$dst" == *.dump ]]; then
            printf 'X' >>"$dst"
        fi
        exit 0
    fi
fi
echo "unexpected mock aws args: $sub1 $sub2 $*" >&2
exit 1
EOF

chmod +x "$mock_bin/pg_restore" "$mock_bin/kubectl" "$mock_bin/aws"

if [[ ! -x "$backup_script" && ! -f "$backup_script" ]]; then
    printf 'FAIL [exists]: backup script missing at %s\n' "$backup_script" >&2
    exit 1
fi

run_backup() {
    env -i PATH="$mock_bin:$PATH" HOME="$tmpdir" MOCK_STATE_DIR="$state_dir" \
        "$@" \
        bash "$backup_script"
}

common_env=(
    BACKUP_NAMESPACE=eightd-demo
    BACKUP_BUCKET=nt548-demo-backups
    BACKUP_RUN_ID=run-001
    BACKUP_APP_SHA=0123456789abcdef0123456789abcdef01234567
    BACKUP_OUT_DIR="$tmpdir/out-ok"
    BACKUP_MODE=k8s
)

# 1. Wrong namespace
assert_fails "wrong-namespace" run_backup \
    BACKUP_NAMESPACE=default \
    BACKUP_BUCKET=nt548-demo-backups \
    BACKUP_RUN_ID=run-ns \
    BACKUP_APP_SHA=0123456789abcdef0123456789abcdef01234567 \
    BACKUP_OUT_DIR="$tmpdir/out-ns" \
    BACKUP_MODE=k8s

# 2. Missing bucket
assert_fails "missing-bucket" run_backup \
    BACKUP_NAMESPACE=eightd-demo \
    BACKUP_RUN_ID=run-nb \
    BACKUP_APP_SHA=0123456789abcdef0123456789abcdef01234567 \
    BACKUP_OUT_DIR="$tmpdir/out-nb" \
    BACKUP_MODE=k8s

# 3. Empty dump
assert_fails "empty-dump" run_backup \
    "${common_env[@]}" BACKUP_OUT_DIR="$tmpdir/out-empty" MOCK_EMPTY_DUMP=1

# 4. Pipeline failure mid-dump
assert_fails "dump-pipeline-failure" run_backup \
    "${common_env[@]}" BACKUP_OUT_DIR="$tmpdir/out-pipe" MOCK_DUMP_PIPE_FAIL=1

# 5. Readback SHA-256 mismatch
assert_fails "readback-sha256-mismatch" run_backup \
    "${common_env[@]}" BACKUP_OUT_DIR="$tmpdir/out-corrupt" MOCK_S3_CORRUPT_READBACK=1

# 6. Public S3 bucket rejected
assert_fails "s3-public-bucket-rejected" run_backup \
    "${common_env[@]}" BACKUP_OUT_DIR="$tmpdir/out-pub" MOCK_S3_PUBLIC=1

# 7. Unencrypted S3 bucket rejected
assert_fails "s3-unencrypted-rejected" run_backup \
    "${common_env[@]}" BACKUP_OUT_DIR="$tmpdir/out-noenc" MOCK_S3_NO_ENC=1

# 8. Fingerprint drift between pre/post dump rejected
rm -f "$state_dir/fp_count"
assert_fails "fingerprint-drift-rejected" run_backup \
    "${common_env[@]}" BACKUP_OUT_DIR="$tmpdir/out-drift" MOCK_FP_DRIFT=1

# 9. Drain stdin on failure without masking pg_restore's exit status.
rm -f "$state_dir/list-status"
if run_backup \
    "${common_env[@]}" BACKUP_RUN_ID=invalid-toc BACKUP_OUT_DIR="$tmpdir/out-bad-toc" MOCK_BAD_LIST=1 \
    >"$tmpdir/out.log" 2>"$tmpdir/err.log" ||
    [[ ! -f "$state_dir/list-status" || "$(<"$state_dir/list-status")" != 17 ]] ||
    [[ -e "$tmpdir/out-bad-toc/metadata.json" ]] ||
    compgen -G "$state_dir/s3/*/nt548/8d/*-invalid-toc/*" >/dev/null; then
    printf 'FAIL [invalid-toc-drain-and-status]\n' >&2
    failed=$((failed + 1))
else
    printf 'PASS [invalid-toc-drain-and-status]\n'
    passed=$((passed + 1))
fi

# 10. Happy path with private encrypted S3 readback verification
rm -f "$state_dir/fp_count"
assert_succeeds "happy-path-k8s-s3" run_backup \
    "${common_env[@]}" BACKUP_OUT_DIR="$tmpdir/out-ok"

if [[ -f "$tmpdir/out-ok/metadata.json" ]]; then
    grep -q '"sha256"' "$tmpdir/out-ok/metadata.json" || { printf 'FAIL [metadata-sha256]\n' >&2; failed=$((failed + 1)); }
    grep -q '"s3Verified": true' "$tmpdir/out-ok/metadata.json" || { printf 'FAIL [metadata-s3-verified]\n' >&2; failed=$((failed + 1)); }
fi

printf 'Summary: %d passed, %d failed\n' "$passed" "$failed"
[[ "$failed" -eq 0 ]]
