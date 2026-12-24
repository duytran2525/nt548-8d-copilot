# TV2 · AWS Academy acceptance · 22 December 2026

All five scenarios passed on the dedicated TV2 EC2 runner. The final Argo CD application was Synced and Healthy. All nine demo Pods were ready. The database gate was open with no owner and no analysis in progress. The final Git tree matched B3, with both temporary test settings removed. See [final verification and history](final-state.json).

[PR #2](https://github.com/duytran2525/nt548-8d-copilot/pull/2) merged as [`13a867d628d692a778716adcf7db0bd21ace97d9`](https://github.com/duytran2525/nt548-8d-copilot/commit/13a867d628d692a778716adcf7db0bd21ace97d9). [Post-merge CI](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/51085341771) passed. The push-triggered Academy run skipped deployment. TV2 dispatched five workflows on `nt548/8d-devops`, all using `eightd-academy-tv2` for deployment. The external manifest source was [`788f531d9743abe8e3600ac4e16881ebee8e3b44`](https://github.com/DungNguyen2203/nt548-8d-copilot-gitops/commit/788f531d9743abe8e3600ac4e16881ebee8e3b44).

| Run | Scope | Actions or channel | Internal revision after run | Result |
|---|---|---|---|---|
| [A](A/run.json) | Bootstrap, then create and verify a synthetic report | [51087507256](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/51087507256) | `1e5824052e` | PASS |
| [B1](B1/run.json) | Drain and replace the backend Pod, trial 1 | [51090147745](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/51090147745) | `6327e81f9b` | PASS |
| [B2](B2/run.json) | Drain and replace the backend Pod, trial 2 | [51091807602](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/51091807602) | `37bb5498c1` | PASS |
| [B3](B3/run.json) | Drain and replace the backend Pod, trial 3 | [51093578428](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/51093578428) | `fc80a51497` | PASS |
| [C](C/run.json) | Expire a short wait, verify the owner and reopen | SSM on EC2 | `0a827a76ed` | PASS |
| [D](D/run.json) | Inject HTTP 503 and automatically revert | [51095761185](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/51095761185) | `28b6be3d1e` | PASS |
| [E](E/run.json) | Test alert delivery independently and restore | SSM on EC2 | `294d4472e2` | PASS |

## Persistence and admission

The baseline report `e3097c6e-2fac-4d4c-9300-cebe70e63be0` was created on Academy after bootstrap. Its canonical D1–D8 SHA-256 was `bb3692a7b7d3e2db39e217b5ec44c46b85c0ca9fbf89475a665f508617021e91`. Strict smoke checked all eight ordered disciplines, the UUID, the hash and three prediction groups. The model version was `7a2e069ac51d9c5b`. The running model file hashed to `7a2e069ac51d9c5b31599f5885b77643833f5e40c368a3afc6c0930a09c9a4ef`.

Each B trial rebuilt the same approved application commit. A temporary 30 s delay applied only on the internal demo branch. The normal upgrade removed it and replaced the backend Pod. In all three trials, the gate closed with one active analysis, a new request returned HTTP 503 with `ANALYSIS_DRAINING` and the row count stayed constant. The active report finished before replacement and retained its hash afterward. A fresh report succeeded after reopening. Compare the [first](B1/verification.json), [second](B2/verification.json) and [third](B3/verification.json) timelines. Pod suffixes are hashed UID aliases.

[C](C/verification.json) used the installed PostgreSQL gate helper with a 4 s deadline. It exited after 4.914 s while one job remained active. Revision `cfb0d84e` was unchanged through abort and reopening by the same owner. Removing the delay created a separate restoration commit. C and E were direct, isolated checks through SSM.

## Fault and recovery

The [release job](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/51095761185) reverted `34184f8c` to `28b6be3d`, restoring the tree of `0a827a76`. The script measured **40 s** from 15:33:18Z to 15:33:58Z, below 90 s. The [13 internal revisions](gitops-history.json) show that the fault candidate declared a different model, `7fa79ce491a8da1b` (SHA-256 `7fa79ce491a8da1b780c4ee171a6b4891d9daca0a6ec4f0e068bea73b75db0cf`). This is the candidate manifest value. The separate post-revert hash was measured on the live Pod. Strict smoke validated the original report and model before admission resumed. The health route returned 200 during sampled Reports API failures.

The [k6 summary](D/continuity.json) and [samples](D/continuity.jsonl) came from a single 300 s run at 1 Hz via an SSM tunnel to the frontend Service. Of 301 samples, 37 returned HTTP 503 and one returned status 0 without a timeout. The longest failure streak was 31 samples. The **45 s** window from 15:33:07.630Z through 15:33:52.630Z includes intermittent successes and ends at sustained recovery after the final 503. At the time, the comparator reported 1 s because it stopped after three good samples following the earlier isolated status 0 at 15:32:51.630Z. The corrected `compare.py` now reports `serverErrorSeconds` = 45 and, counting from that isolated connection failure, `disruptionSeconds` = 61. [Both measures](D/verification.json) are retained. [Two backend image IDs](D/runtime-transition.json) were visible during termination of the prior Pod. The [stable inventory](D/runtime.json) matches the restored release.

The [separate alert exercise](E/verification.json) used the original Prometheus range samples at 5 s intervals and the internal receiver timestamps. The first failed probe at 15:37:16.952Z preceded firing by **19.586 s** (target ≤30 s). The first recovered probe at 15:38:01.952Z preceded resolution by **4.587 s** (target ≤60 s). Both notifications refer to the same alert instance.

## Images and evidence

The first two columns below were collected separately. They matched the OCI index in these builds. Containerd reported the platform configuration digest. [Full values and the verified manifest chain](final-state.json) are retained. GitOps revert commits inherit the manifest source from their restored tree even when the commit message lacks a source trailer.

| Service | Docker ID prefix | GHCR digest prefix | Running config prefix |
|---|---|---|---|
| frontend | `b5a38ae3b074` | `b5a38ae3b074` | `c13a33b7db8c` |
| backend | `97742c6091de` | `97742c6091de` | `1d21c34cd956` |
| model | `b170c2679cd5` | `b170c2679cd5` | `b3be79a488cf` |

[Argo CD selected status fields via kubectl](E/argocd.jpg) · [API response](E/api.jpg) · [Grafana panels 1–3](E/grafana-top.jpg) · [Grafana panels 4–8](E/grafana-bottom.jpg). Dashboard times are GMT+7. Machine-readable timestamps are UTC. The API image is limited to synthetic ID and status. The Argo CD capture shows the filtered command output through SSM.

During bootstrap, outbound SSH to GitHub on port 22 timed out. The TV2 runner account used [GitHub SSH over port 443](https://docs.github.com/en/authentication/troubleshooting-ssh/using-ssh-over-the-https-port) with strict host checking. This node-local setting is outside the provisioning code. Migration retried while PostgreSQL started. The cluster also emitted image pull secret warnings. The verified local imports and all running images were checked independently.

## Recheck the measurements

K3s v1.33.5+k3s1, PostgreSQL 16.14, Node.js v18.19.1 on the node and k6 v2.4.0 on the operator machine. From the repository root, use the following read-only command to reproduce the default comparison. The saved summary uses localhost for the loopback host.

```sh
dir=ops/submission/evidence/tv2-academy-20261222T145109Z/D
python ops/perf/compare.py --continuity "$dir/continuity.json" "$dir/continuity.jsonl" --revert-start 2026-12-22T15:33:18Z --revert-end 2026-12-22T15:33:58Z
```

To reproduce the fault window, sort the JSONL samples by start time. Subtract the timestamp of the first 503 from the first sample following the last 503. Confirm every subsequent sample has valid content. Use the stored results to review the completed runs. Bootstrap requires an empty internal repository and must not be repeated on this deployment.
