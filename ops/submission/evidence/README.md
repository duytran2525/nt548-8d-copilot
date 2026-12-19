# Hồ sơ nghiệm thu NT548

[Phân công và mục tiêu](../../../docs/LO_TRINH_7_NGAY_NT548.md) · [Checklist kỹ thuật](../../../docs/superpowers/plans/2026-12-19-nt548-8d-copilot.md) · [Biên bản](../../VERIFICATION.md)

## Cách lưu một lần chạy

TV2 lưu bản gốc trong `ops/.local/evidence/<run-id>/` trên máy thử. TV1 kiểm tra, loại thông tin đăng nhập và chỉ đưa kết quả đã lọc vào `ops/submission/evidence/<run-id>/`. Mỗi thư mục có một `run.json` như [lần kiểm tra ban đầu](tv1-baseline-865ea90/run.json). Dùng mã riêng cho mỗi lần chạy, giữ cả ca lỗi và ca chạy lại.

| Trường | Giá trị cần ghi |
|---|---|
| `runId`, `env` | Tên thư mục, máy và môi trường thử. Tách local, Compose, k3d, CI và Academy. |
| `appSha` | SHA Git đầy đủ của mã ứng dụng thực sự chạy. Khi chỉ sửa tài liệu sau đó, giữ SHA đã thử. |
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
