# NT548 PostgreSQL 16 Backup & Isolated Restore (B1–B2)

Manual, verifiable backup and recovery scripts for the isolated `eightd-demo`
PostgreSQL 16 (`pgvector/pgvector:0.8.2-pg16`) database.

## Scope & Limits

- Manual execution only (run before a controlled deployment or demo rehearsal).
- Do not claim a periodic RPO from a single manual backup.
- S3 uploads require a private bucket with all four Block Public Access flags
  enabled and default server-side encryption enabled. Never store credentials
  in Kubernetes manifests or Git.
- SHA-256 integrity is verified by reading back the uploaded object (never
  inferred from S3 ETag) and again before `restore-test.sh` connects to any
  target database.
- `restore-test.sh` never passes `--clean` and only accepts fresh database
  names matching `eightd_restore_<suffix>`.

## Run once before deployment (Kubernetes + private S3)

```bash
BACKUP_MODE=k8s \
BACKUP_NAMESPACE=eightd-demo \
BACKUP_BUCKET="<private-bucket-name>" \
BACKUP_RUN_ID="<run-id>" \
BACKUP_APP_SHA="$(git rev-parse HEAD)" \
BACKUP_OUT_DIR="ops/.local/evidence/<run-id>/backup" \
bash ops/backup/backup.sh
```

## Isolated local verification (without S3 credentials)

Use `BACKUP_SKIP_S3=true` and `BACKUP_MODE=compose` when AWS/S3 permissions are
not yet available. The generated `metadata.json` explicitly records
`"s3Verified": false`.

## Restore into an isolated PostgreSQL 16 container

> **Before reusing the restore script at `caebf9b`**, review the [TV2 handoff](../TV2-AWS-HANDOFF.md). Cleanup is registered before container creation and uses the requested name. A name collision could remove an existing container. Fix cleanup to use only the ID returned by a successful creation, then verify the collision case before another restore. Keep the download directory empty and separate from the original backup.

```bash
RESTORE_RUN_ID="<run-id>" \
RESTORE_TARGET_DB="eightd_restore_<run_id_alnum>" \
RESTORE_SOURCE_DIR="ops/.local/evidence/<run-id>/backup" \
RESTORE_TARGET_CONTAINER="eightd-restore-<run-id>" \
RESTORE_SPAWN_CONTAINER=true \
RESTORE_OUT_DIR="ops/.local/evidence/<run-id>/restore" \
bash ops/backup/restore-test.sh
```

For a download from S3, set `RESTORE_SOURCE_DIR` to a **new empty directory**, not the backup directory shown above. Also set `RESTORE_S3_URI="s3://<bucket>/nt548/8d/<UTC>-<run-id>"`. Use the prefix without the final `/backup.dump`. The script downloads the dump and metadata before verification and restore.

## Retention policy (lab limits)

Keep at least the latest verified pre-deployment backup and the defense backup
until grading finishes. Delete scratch backups by run prefix after collecting
sanitized evidence (`restore-result.json` and SHA-256 hashes — never raw dumps).

## Dry-run tests

```bash
bash ops/tests/backup.test.sh
bash ops/tests/restore.test.sh
```
