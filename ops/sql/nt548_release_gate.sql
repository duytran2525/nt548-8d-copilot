-- Idempotent singleton release gate for NT548 R2 controlled deployments.
-- Must match srv/src/domain/eightd/releaseGate.ts:
--   SELECT closed FROM nt548_release_gate WHERE id = 1 FOR UPDATE
CREATE TABLE IF NOT EXISTS nt548_release_gate (
    id INTEGER PRIMARY KEY CHECK (id = 1),
    closed BOOLEAN NOT NULL DEFAULT FALSE,
    owner_run VARCHAR(64),
    closed_at TIMESTAMPTZ
);

INSERT INTO nt548_release_gate (id, closed, owner_run, closed_at)
VALUES (1, FALSE, NULL, NULL)
ON CONFLICT (id) DO NOTHING;
