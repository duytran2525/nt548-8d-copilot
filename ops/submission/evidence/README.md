# Hồ sơ nghiệm thu NT548

[Lộ trình và mục tiêu](../../../docs/LO_TRINH_7_NGAY_NT548.md) · [Checklist kỹ thuật](../../../docs/superpowers/plans/2026-12-19-nt548-8d-copilot.md) · [Biên bản](../../VERIFICATION.md)

## Đọc minh chứng của PR #2 theo môi trường

| Thư mục | Nên mở trước | Giới hạn |
|---|---|---|
| [ci-50610422588](ci-50610422588/run.json) | Bản ghi tóm tắt từ [GitHub Actions](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/50610422588), [metrics từ image](ci-50610422588/model-metrics.json), [đối chứng](ci-50610422588/rejected.json), [kết quả sai hash](ci-50610422588/smoke-mismatch.json) | Lượt PR `caebf9b` trên runner GitHub. ID từ Docker và metadata Trivy ghi ở hai trường riêng. |
| [tv2-r1-r2-m-compose](tv2-r1-r2-m-compose/) | [Kết quả đóng tiếp nhận](tv2-r1-r2-m-compose/drain-summary.json) và các tệp `smoke-*.json` | Báo cáo và mã mô hình của lần build ở máy thử. |
| [tv2-k3s-local-r3-o2](tv2-k3s-local-r3-o2/) | [Ba lượt đổi Pod và hoàn tác](tv2-k3s-local-r3-o2/gitops-evidence.json), [mốc probe](tv2-k3s-local-r3-o2/prometheus-o2-summary.json) và [receiver](tv2-k3s-local-r3-o2/alert-receiver-events.json) | So đúng cửa sổ thời gian của từng lượt, dùng UTC. |
| [tv2-o1-grafana-screenshots](tv2-o1-grafana-screenshots/) | [Giao diện](tv2-o1-grafana-screenshots/eightd-copilot-ui.png), [Grafana](tv2-o1-grafana-screenshots/grafana-eightd-dashboard.png), [số đếm](tv2-o1-grafana-screenshots/o1-metrics-verification.json) | Ảnh là một thời điểm. Ô thiếu dữ liệu không cho biết tỷ lệ lỗi bằng 0. |
| [tv2-k1-k2-win11-compose](tv2-k1-k2-win11-compose/) | [Điều kiện thử](tv2-k1-k2-win11-compose/env-metadata.json) và [so sánh](tv2-k1-k2-win11-compose/compare-result.json) | 6 lần tải trên Compose. `rollout*.json` và `rollback*.json` lại dùng Service trong k3d. |
| [tv2-b1b2-s3-20261220T095303Z](tv2-b1b2-s3-20261220T095303Z/run.json) | [Bản sao](tv2-b1b2-s3-20261220T095303Z/backup-metadata.json) và [phục hồi](tv2-b1b2-s3-20261220T095303Z/restore-result.json) | Dùng bộ này để chứng minh S3 thay cho [lượt chỉ dùng local](tv2-b1b2-local-pg16/run.json). Không thay `appSha` của bản đã thử bằng commit tài liệu. |

<a id="doi-chieu-k6"></a>

## Đối chiếu k6 mà không cần cài k6

Chạy từ gốc repo bằng PowerShell 7 với Python. Lệnh sau chỉ đọc sáu tệp kết quả. Mã thoát 0 xác nhận dữ liệu đủ điều kiện và không vi phạm ngưỡng. So kết quả với `compare-result.json`.

```powershell
$dir = 'ops/submission/evidence/tv2-k1-k2-win11-compose'
$before = 1..3 | ForEach-Object { "$dir/before-$_.json" }
$after = 1..3 | ForEach-Object { "$dir/after-$_.json" }
python ops/perf/compare.py --before @before --after @after
if ($LASTEXITCODE) { throw 'Check k6 input and thresholds' }
```

Lấy trung vị của ba p95 từng API. Kết quả có thể tính lại đầy đủ từ sáu tệp trên. Riêng gián đoạn, [phân tích rollback](tv2-k1-k2-win11-compose/rollback-analysis.json) cho phép kiểm tra chênh lệch giữa hai mốc UTC. Để tính lại chuỗi lỗi từ từng mẫu, cần JSONL gốc theo [hướng dẫn continuity](../../perf/README.md).

## Cách lưu một lần chạy mới

TV2 lưu bản gốc trong `ops/.local/evidence/<run-id>/` trên máy thử. TV1 kiểm tra, loại thông tin đăng nhập và chỉ đưa kết quả đã lọc vào `ops/submission/evidence/<run-id>/`. Mỗi lượt mới cần `run.json` như [lần kiểm tra ban đầu](tv1-baseline-865ea90/run.json). Dùng mã riêng cho mỗi lần chạy, giữ cả ca lỗi và ca chạy lại.

| Trường | Giá trị cần ghi |
|---|---|
| `runId`, `env` | Tên thư mục, máy và môi trường thử. Tách local, Compose, k3d, CI và Academy. |
| `appSha` | SHA đầy đủ của mã thực sự chạy. Nếu làm việc trên cây chưa sạch, ghi HEAD gốc, tệp đã đổi và hash của tệp đã thử. Khi chỉ sửa tài liệu sau đó, giữ SHA đã thử. |
| `manifestSourceSha`, `gitopsSha` | Commit nguồn manifest và commit mà Argo CD đồng bộ. Ghi riêng các revision trước, lỗi và phục hồi khi rollback. |
| `imageDigests`, `modelVersion` | Digest registry theo dịch vụ và mã mô hình do API trả. Với lần thử ngoại tuyến, ghi rõ mã model lấy từ metrics. |
| `reportId` | UUID của báo cáo tổng hợp. Đối chiếu thêm `reportSha256` khi thử qua cập nhật. |
| `startedAt`, `endedAt` | Thời gian UTC ISO 8601, gồm ký hiệu Z. |
| `result`, `scope`, `checks` | `passed`, `failed` hoặc `not_run`, phạm vi thực hiện và kết quả từng phép kiểm. Dùng null và giải thích trong `scope` khi trường không áp dụng. |

Đính kèm JSON đã lọc, URL lượt chạy, câu lệnh và phiên bản công cụ để người thứ hai chạy lại. Kiểm tra nội dung trước khi stage từng tệp. Không đưa dump, nội dung báo cáo khách hàng, khóa, địa chỉ máy, tệp môi trường, Terraform state hoặc log chưa lọc vào Git.

## Chạy lại phần kiểm tra của ngày 19/12/2026

Dùng bản mã `2e5729f` với cùng phụ thuộc như [lần chạy Windows](tv1-local-2e5729f/run.json). Kiểm tra từ thư mục gốc bằng PowerShell 7. Các bài dưới đây chạy ngoại tuyến với dữ liệu mô phỏng.

```powershell
npm.cmd run typecheck
node node_modules/typescript/bin/tsc --project tsconfig.build.json --noEmit
npm.cmd test -- --runInBand
node --test ops/tests/report-check.test.mjs ops/tests/model-version.test.mjs ops/tests/set-release.test.mjs ops/perf/eightd.test.mjs
python -m unittest discover -s ops/ml/tests
python -m unittest discover -s ops/tests -p test_perf.py
```

Để kiểm tra mô hình huấn luyện tại chỗ, dùng khối lệnh bên dưới trên bản mới rồi chạy `python ops/ml/verify_artifacts.py "$run/accepted"`. Để kiểm tra image và API, xem [hướng dẫn Compose](../../README.md) cùng [workflow CI](../../../.github/workflows/nt548-ci.yml). Lần [CI 50508472566](ci-50508472566/run.json) còn kiểm tra trường hợp đóng tiếp nhận bằng một bảng thử trong PostgreSQL tạm.

## Chạy lại mốc gốc trên máy TV1

Tại một bản mã nguồn riêng của `865ea90` với bộ phụ thuộc sẵn có, chạy từ thư mục gốc. Dùng thư mục đầu ra mới cho mỗi lần để tránh đọc nhầm model cũ.

```powershell
npm.cmd run typecheck
npm.cmd test -- --runInBand
$run = "ops/.local/evidence/baseline-$(Get-Date -Format yyyyMMdd-HHmmss)"
python ops/ml/train.py --output "$run/accepted"
python ops/ml/train.py --majority-baseline --output "$run/rejected"
if ($LASTEXITCODE -ne 2 -or (Test-Path "$run/rejected/model.joblib")) { throw 'Negative control failed' }
```

Mốc đã đo gồm 1.446 kiểm thử đạt, 22 bài Graph bỏ qua, [F1-macro 1,00](tv1-baseline-865ea90/accepted.json) và [đối chứng 0,167](tv1-baseline-865ea90/rejected.json) bị chặn. Dữ liệu đánh giá gồm 15 mẫu mô phỏng. Phép đo này chỉ kiểm tra mô hình phân loại và cổng phát hành. Mã model giữa hai nền tảng có thể khác nhau. Kiểm tra tính nhất quán trong cùng lượt build, từ image đến dịch vụ.

Khi so sánh hiệu năng, dùng ba lượt tải trên mỗi bản với cùng máy và đường mạng. Đo riêng khoảng gián đoạn qua API và thời gian tính từ lúc revert. Liệt kê các phép kiểm tích hợp chưa chạy và người phụ trách trong biên bản.
