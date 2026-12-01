# 8D Copilot - Internal Verification Runbook

## Purpose and limits

The `verify:sprint1` command runs the internal regression harness.

The harness exercises dataset validation, case mapping, precedent lookup and stop rules. It does **not** call LLM drafting and cannot establish end-to-end AI latency, root-cause accuracy or business ROI.

## Run the checks

From the repository root, with the environment prepared using [RUNNING-LOCAL.md](../RUNNING-LOCAL.md):

```bash
npm run verify:sprint1
npm run verify:sprint1 -- --json
npm run verify:sprint1 -- --judge-input path/to/case.json
```

Read the actual result of the run. Record the date, commit, database mode, input case and expected/actual outcome. A prior PASS or a sample console transcript is not evidence that the current version passes.

## Coverage

| Scenario | What to inspect |
| - | - |
| Happy path | Valid input maps successfully and retrieves the expected qualifying precedent |
| Dirty data | Normalization is visible; uncertain facts require confirmation |
| Conflicting evidence | Contradictions trigger the appropriate review/stop |
| No qualifying precedent | The application does not cite an unsupported precedent and escalates appropriately |
| Additional input | Malformed payloads receive a useful validation error; valid cases follow the same code path |

Exact inputs and expected outcomes live in the test fixtures. This documentation update does not modify the fixtures. Retrieval thresholds depend on the selected profile; do not translate profile points into an unsupported universal similarity percentage.

## Demonstrate the product separately

Open the User & Judge Guide at `/#/guide` on the configured frontend URL. Existing UI labels such as “Sprint 1” and “Run 90s Verify Suite” refer to the internal harness. If the backend is unavailable, report the error and retry after recovery; do not substitute recorded PASS rows.

To verify the drafting workflow, run it separately and inspect the retrieved source, proposed explanation, stop conditions, human decision and audit record. Clearly label seeded data.

## Evidence to retain

- Harness output for the exact code version being demonstrated.
- Separate AI drafting observations with provider/model, configuration, latency and failures.
- Human review notes: missing evidence, corrections and whether the proposed next step is usable.
- Business measurements with the same task, input and acceptance criteria on both sides of a comparison.

See the [NT548 verification evidence](../ops/VERIFICATION.md) for recorded deployment and rollback checks.
