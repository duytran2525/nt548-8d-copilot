# Nghiệm thu 8D Copilot · NT548.R12

## Kết quả ngày 20/12/2026 · Nhóm 4

[PR #2](https://github.com/duytran2525/nt548-8d-copilot/pull/2) tập hợp mã và minh chứng ở `caebf9b`. Trên k3d, ba lần đổi Pod giữ nguyên báo cáo đã phân tích. Trên Compose, cả 7.209 yêu cầu trong sáu lượt đo tải ổn định đều thành công. Nhóm khôi phục bản sao từ S3 thật vào PostgreSQL tách biệt trong 41 giây. **Phiên bản này chưa được nghiệm thu trên EC2.**

[Báo cáo HTML](submission/NT548-8D-Copilot-Bao-cao.html) · [Bản Word](submission/NT548-8D-Copilot-Bao-cao.docx) · [Slide HTML](submission/NT548-8D-Copilot-Slide.html)

[Bảng 12 ca](../docs/superpowers/plans/2026-12-19-nt548-8d-copilot.md#nghiem-thu) · [Hồ sơ minh chứng](submission/evidence/README.md) · [Bàn giao AWS](TV2-AWS-HANDOFF.md)

| Phạm vi | Mốc nguồn | Có thể kết luận |
|---|---|---|
| [CI của PR #2](submission/evidence/ci-50610422588/run.json) | `caebf9b` | Kiểm thử, build và xác minh trên runner GitHub. Không xuất bản registry hoặc chạy CD trong lượt PR. |
| [Compose Windows](submission/evidence/tv2-k1-k2-win11-compose/env-metadata.json) | `865ea90` → `275bfcc` | Đo tải ổn định theo cùng đường mạng loopback, máy, báo cáo và kịch bản. |
| [K3s trên k3d](submission/evidence/tv2-k3s-local-r3-o2/gitops-evidence.json) | `appSha` ghi nhận là `275bfcc` | Ba lần thay Pod, một lần hoàn tác. Mã hỗ trợ kiểm tra ban đầu có bản sửa tiếp theo ở `89b9639`. Không suy ra toàn bộ công cụ chạy từ checkout sạch của `275bfcc`. |
| [Khôi phục S3](submission/evidence/tv2-b1b2-s3-20261220T095303Z/run.json) | `7c9780a` cùng bản sửa Windows tại máy thử | S3 riêng tư trên AWS Academy, DB nguồn là k3d, DB đích là container Docker mới. Bản sửa và kết quả được commit ở `caebf9b`. |
| AWS Academy EC2 | [Lượt ngày 01/12](../docs/minh-chung-nt548/46622539923/deploy-excerpt.txt) | 49 giây từ lúc bắt đầu hoàn tác là mốc lịch sử. Không dùng làm kết quả EC2 của PR #2. |

### CI và tính đúng đắn của báo cáo

Cả ba job trong [lượt 50610422588](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/50610422588) đều đạt.

- [Ứng dụng](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/50610422588/job/156165313934) có 1.487 bài Jest đạt, 22 bài Graph bỏ qua và 34 bài Node đạt. [Báo cáo mẫu](submission/evidence/ci-50610422588/smoke.json) sau hai lần khởi động lại giữ nguyên ID và hash. Trivy quét ba tệp image và không báo lỗ hổng CRITICAL có bản vá theo bộ lọc của CI. [Bản ghi](submission/evidence/ci-50610422588/run.json) lưu riêng ID Docker và `Metadata.ImageID` từ Trivy vì các giá trị khác nhau. Chưa xác minh quan hệ giữa hai loại ID này.
- [Hạ tầng](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/50610422588/job/156165313891) đạt Terraform validate, kiểm tra cú pháp Ansible và render manifest. Checkov đạt 3 phép kiểm và chặn mẫu SSH mở cho mọi IPv4. Promtool kiểm tra 3 quy tắc với [6 ca thử](tests/alerts/cases.yml).
- [Mô hình và phép đo](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/50610422588/job/156165313595) đạt 8 bài Python về model và 12 bài về hiệu năng. [Mô hình đối chứng](submission/evidence/ci-50610422588/rejected.json) đạt F1-macro 0,167, thấp hơn ngưỡng 0,70 và bị chặn.

[Thử trên Compose](submission/evidence/tv2-r1-r2-m-compose/drain-summary.json) gửi 10 yêu cầu, đóng tiếp nhận rồi gửi thêm 10. Có 10 báo cáo được nhận và 10 phản hồi `503 ANALYSIS_DRAINING`. Số hàng mới khớp số yêu cầu được nhận. Hệ thống nhận lại báo cáo sau khi mở khóa. Đây là một đợt gồm 20 yêu cầu. [Mã thử](tests/drain.integration.mjs) kiểm tra các báo cáo được nhận, nhưng vẫn chấp nhận trường hợp chờ ngắn thành công nên chưa chứng minh được ca hết hạn trên cụm.

### Báo cáo và model qua các lần thay đổi

| Kiểm tra | Nguồn và kết quả |
|---|---|
| Bảo toàn D1–D8 | Trên Compose, so [trước](submission/evidence/tv2-r1-r2-m-compose/smoke-initial.json), [sau lần 1](submission/evidence/tv2-r1-r2-m-compose/smoke-after-restart-1.json), [sau lần 2](submission/evidence/tv2-r1-r2-m-compose/smoke-after-restart-2.json). Cả ba có cùng UUID, `Analyzed`, 8 mã đúng thứ tự và cùng SHA-256 của nội dung chuẩn hóa. |
| Phát hiện sai lệch | [Sai hash](submission/evidence/tv2-r1-r2-m-compose/smoke-wrong-hash.json) và [sai model](submission/evidence/tv2-r1-r2-m-compose/smoke-wrong-model.json) đều bị từ chối đúng lý do. |
| Nhận diện model | [Metrics của TV2](submission/evidence/tv2-r1-r2-m-compose/model-metrics.json), [health](submission/evidence/tv2-r1-r2-m-compose/model-health.json), smoke và dữ liệu GitOps cùng mã `7a2e069ac51d9c5b`. [Image CI Linux](submission/evidence/ci-50610422588/model-metrics.json) có mã riêng `7fa79ce491a8da1b`. Chỉ so trong cùng lượt build. F1-macro 1,000 trên 15 mẫu mô phỏng đánh giá bộ phân loại. LLM tạo báo cáo chạy ở chế độ mô phỏng. |
| RollingUpdate | [Ba lượt](submission/evidence/tv2-k3s-local-r3-o2/gitops-evidence.json) đều đổi Pod thật, giữ UUID `78e6b049-418f-4953-b77f-2c7678439015`, SHA-256 và phiên bản model. [Script](scripts/local-k3s.ps1) dùng cùng image và thay annotation sau khi báo cáo đã hoàn tất. Còn thiếu lần đóng khóa bắt đúng lúc báo cáo đang `Analyzing`. |
| Hoàn tác khi API trả 503 | Lượt R3 từ `ae671ed` qua `a68466e` đến revision hoàn tác `9a0bc81`. Từ 17:37:11,208 đến 17:37:33,004 UTC ngày 19/12, tính từ lúc bắt đầu revert đến khi smoke đạt, hết **21,8 giây**. Mục tiêu dưới 90 giây. |

Trong [diễn tập cục bộ](scripts/local-k3s.ps1#L303), script chạy `git revert` sau phép kiểm bản lỗi, rồi mới đối chiếu kết quả 503 và báo cáo sau phục hồi. Số đo xác nhận tốc độ phục hồi theo kịch bản. Cần một lượt phát hành thực để chứng minh [workflow Academy](scripts/release-academy.sh#L110) giữ bản đạt và chỉ hoàn tác khi kiểm tra thất bại, có bản tốt và HEAD vẫn đúng.

### Giám sát và cảnh báo

[Xem giao diện](submission/evidence/tv2-o1-grafana-screenshots/eightd-copilot-ui.png) · [Grafana với 8 panel](submission/evidence/tv2-o1-grafana-screenshots/grafana-eightd-dashboard.png) · [Cấu hình Prometheus](k8s/observability/prometheus.yml)

[Phép thử O1](submission/evidence/tv2-o1-grafana-screenshots/o1-metrics-verification.json) gửi 20 yêu cầu đọc, 5 gợi ý và 1 lượt phân tích. Bộ đếm đọc tăng 23, gợi ý tăng 5 và `Analyzed` tăng 1. Prometheus cũng thăm dò API. Chưa tách được nguồn của ba lượt đọc tăng thêm. Kiểm tra không phát hiện UUID trong nhãn và frontend không công bố `/metrics`. Ô 5xx hiển thị “No data” trong ảnh, không thể dùng ô này để kết luận tỷ lệ lỗi bằng 0.

Trong **lượt O2 riêng** ngày 19/12 UTC, health của backend và model đều đạt. [Mốc probe](submission/evidence/tv2-k3s-local-r3-o2/prometheus-o2-summary.json) và [webhook trong cụm](submission/evidence/tv2-k3s-local-r3-o2/alert-receiver-events.json) cho thấy hai độ trễ sau.

| Sự kiện | Probe đầu tiên | Receiver nhận | Độ trễ | Mục tiêu |
|---|---|---|---:|---:|
| HTTP 503 → firing | 17:37:55 | 17:38:11,522 | 16,5 s | ≤ 30 s |
| HTTP 200 → resolved | 17:38:55 | 17:39:01,521 | 6,5 s | ≤ 60 s |

### k6 · Sáu lượt đo tải ổn định

Mỗi lượt đo 120 giây ở 8 GET và 2 POST mỗi giây. [Cấu hình](submission/evidence/tv2-k1-k2-win11-compose/env-metadata.json) dùng k6 2.4.0 và Docker Compose trên Windows 11. [Kịch bản](perf/README.md) quy định làm nóng 30 giây riêng. Hồ sơ không lưu log làm nóng hay kết quả ép ngưỡng âm. Bộ so sánh cho phép thêm tối đa một yêu cầu tại biên thời gian mỗi route. Cả sáu lượt đều không bỏ lượt, không lỗi HTTP, không có nội dung sai.

| Phiên bản | Lượt | GET / POST | RPS thực | p95 Reports (ms) | p95 Suggest (ms) |
|---|---:|---:|---:|---:|---:|
| `865ea90` | [1](submission/evidence/tv2-k1-k2-win11-compose/before-1.json) | 961 / 241 | 10,0145 | 23,284 | 29,603 |
| `865ea90` | [2](submission/evidence/tv2-k1-k2-win11-compose/before-2.json) | 961 / 241 | 10,0155 | 17,240 | 22,904 |
| `865ea90` | [3](submission/evidence/tv2-k1-k2-win11-compose/before-3.json) | 960 / 241 | 10,0074 | 12,845 | 19,068 |
| `275bfcc` | [1](submission/evidence/tv2-k1-k2-win11-compose/after-1.json) | 961 / 241 | 10,0152 | 17,541 | 24,957 |
| `275bfcc` | [2](submission/evidence/tv2-k1-k2-win11-compose/after-2.json) | 960 / 241 | 10,0077 | 10,051 | 14,441 |
| `275bfcc` | [3](submission/evidence/tv2-k1-k2-win11-compose/after-3.json) | 960 / 241 | 10,0078 | 9,782 | 14,256 |

[Chạy lại bộ so sánh](submission/evidence/README.md#doi-chieu-k6) cho kết quả khớp [JSON đã lưu](submission/evidence/tv2-k1-k2-win11-compose/compare-result.json). Trung vị của ba p95 Reports từ **17,24 xuống 10,05 ms** (−41,70%). Suggest từ **22,90 xuống 14,44 ms** (−36,95%). Cả hai nhóm đều có xu hướng nhanh dần qua ba lượt. Sáu lượt cùng một máy chỉ mô tả môi trường đã đo, chưa đủ để kết luận nguyên nhân hoặc dự báo hiệu năng trên EC2.

### k6 · Đọc liên tục trong cụm k3d

| Kịch bản | Số mẫu lỗi | Quan sát ở độ phân giải 1 giây |
|---|---:|---|
| [Cập nhật tốt](submission/evidence/tv2-k1-k2-win11-compose/rollout-analysis.json) | 0/76 | Không quan sát thấy lỗi. Gián đoạn ngắn hơn khoảng lấy mẫu có thể không được ghi nhận. |
| [Diễn tập rollback](submission/evidence/tv2-k1-k2-win11-compose/rollback-analysis.json) | 20/106 | Chuỗi lỗi dài nhất 13 mẫu. Từ lỗi đầu 17:52:22,167 UTC đến mẫu tốt đầu của ba mẫu tốt liên tiếp 17:52:44,166 UTC là **21,999 s**. Thời gian revert riêng là **21,744 s**. |

Các lượt này dùng Service nội bộ của k3d. Số mẫu và số lỗi khớp [tóm tắt cập nhật](submission/evidence/tv2-k1-k2-win11-compose/rollout.json) và [tóm tắt rollback](submission/evidence/tv2-k1-k2-win11-compose/rollback.json). Git chỉ lưu tóm tắt và kết quả phân tích. Muốn tính lại từng chuỗi lỗi cần JSONL gốc trên máy đo. Không ghép các mốc trên với R3 hay O2.

### S3 · Khôi phục ngoài DB nguồn

1. [Bản sao](submission/evidence/tv2-b1b2-s3-20261220T095303Z/backup-metadata.json) được tạo lúc 09:53:05 UTC ngày 20/12/2026. PostgreSQL 16 trên k3d xuất 628.934 byte. [Nhật ký đã lọc](submission/evidence/tv2-b1b2-s3-20261220T095303Z/run.json) ghi đủ bốn cờ chặn truy cập công khai, mã hóa AES256 và kết quả đối chiếu SHA-256 sau khi tải ngược từ S3.
2. [Lần phục hồi](submission/evidence/tv2-b1b2-s3-20261220T095303Z/restore-result.json) bắt đầu sau khi tạo bản sao 33 giây, từ 09:53:38 đến 09:54:19 UTC, hết **41 giây** so với mục tiêu 600 giây. DB đích nằm trong container Docker PostgreSQL 16 mới. 48 báo cáo, 384 bước, 108 sự kiện duyệt và cả ba [hash tổng hợp](backup/fingerprint.sql) khớp. Số báo cáo `Analyzed` thiếu hoặc trùng bước bằng 0.
3. Thêm một byte vào bản sao thử làm kiểm tra SHA-256 dừng với mã 1 trước khi gọi Docker. Các ca tên DB sai và DB đã tồn tại được kiểm tra bằng [lệnh giả lập](tests/restore.test.sh). Trước lần restore tiếp theo, xử lý trường hợp trùng tên container theo [bàn giao TV2](TV2-AWS-HANDOFF.md).
4. Đây là một lần sao lưu thủ công với S3 thật. Chưa đo chu kỳ sao lưu, khả năng dựng lại toàn bộ node hoặc thời gian đưa ứng dụng trở lại sau mất EC2.

---

## Lịch sử · ngày 19/12/2026

Mã ứng dụng [`2e5729f`](https://github.com/duytran2525/nt548-8d-copilot/commit/2e5729f9c57c9a0524a4cb9ee7dde38965d4cfac) đã qua cả ba job `app`, `infrastructure` và `model` trong [GitHub Actions 50508472566](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/50508472566). Mốc này có trước các phép đo của PR #2. Các mục chờ bên dưới phản ánh trạng thái ở ngày 19/12.

| Phép kiểm | Quan sát và nguồn đối chiếu |
|---|---|
| Mốc gốc | [Thử API giả lập](../docs/minh-chung-nt548/smoke-local.json) cho thấy bản `865ea90` vẫn báo thành công khi trạng thái là `Failed` hoặc `Analyzing`. Bản mới đòi đúng ID, trạng thái `Analyzed`, đủ tám bước có nội dung và chỉ chờ tối đa 120 giây. |
| Máy phát triển | [Mốc gốc](submission/evidence/tv1-baseline-865ea90/run.json) có 1.446 bài Jest đạt. [Bản mới](submission/evidence/tv1-local-2e5729f/run.json) có 1.484 bài đạt, tăng 38 bài. Cả hai bỏ qua 22 bài Graph. Hai phép kiểm TypeScript, 28 bài Node và 19 bài Python đều đạt trên bản mới. |
| Tiếp nhận việc trên PostgreSQL | Khi khóa đóng, [API trả 503 kèm ANALYSIS_DRAINING](submission/evidence/ci-50508472566/admission.json) và số dòng báo cáo không tăng. CI mở khóa của chính lượt thử rồi tạo báo cáo qua SAP CAP. Bảng khóa nằm trong DB tạm của CI. |
| Dữ liệu qua hai lần khởi động lại | Cùng ID `167b4116-1612-4a28-b50d-e21588610ca1`, cùng D1–D8 và cùng SHA-256 ở ba thời điểm [trước](submission/evidence/ci-50508472566/smoke.json), [sau lần 1](submission/evidence/ci-50508472566/smoke-after-1.json) và [sau lần 2](submission/evidence/ci-50508472566/smoke-after-2.json). [Cố ý đổi hash](submission/evidence/ci-50508472566/smoke-mismatch.json) khiến lệnh thoát mã 1 đúng lý do. |
| Mô hình và API | [Metrics từ image](submission/evidence/ci-50508472566/model-metrics.json) có mã `7fa79ce491a8da1b` khớp cả ba lần đọc. F1-macro đạt 1,000 trên 15 mẫu mô phỏng. [Đối chứng](submission/evidence/ci-50508472566/rejected.json) đạt 0,167, dưới ngưỡng 0,70. LLM chạy ở chế độ mô phỏng. |
| Hạ tầng và giám sát | [Tổng kết CI](submission/evidence/ci-50508472566/run.json) ghi nhận Checkov đạt 3 phép kiểm và chặn mẫu mở SSH cho mọi IPv4. Trivy không phát hiện lỗi CRITICAL có bản vá trong ba image. Ba quy tắc Prometheus vượt qua [6 tình huống mô phỏng](tests/alerts/cases.yml). |

**Giới hạn của lần chạy.** Compose khởi động lại backend sau khi báo cáo đã hoàn tất. Để xác minh một tác vụ đang chạy được bảo toàn, cần đóng nhận việc, đợi việc cũ và cập nhật Pod thật. Các bước tiếp theo gồm thử timeout và rollback, đối chiếu model cũ, đo thông báo firing/resolved, [đo k6 trước và sau](perf/README.md) và thử restore từ S3 vào DB tách biệt. PR này chưa triển khai lên AWS.

**Hồ sơ tại mốc này.** [Báo cáo cũ](https://github.com/duytran2525/nt548-8d-copilot/blob/e19715400e8798c10e6f1b928efbbeb71950d8a6/ops/submission/NT548-8D-Copilot-Bao-cao.docx) · [PowerPoint cũ](submission/NT548-8D-Copilot-Slide.pptx) · [Video 35 giây](submission/NT548-8D-Copilot-Minh-chung.webm) · [Hướng dẫn tái hiện](submission/evidence/README.md). Video dựng lại các mốc từ JSON và log đã lọc để trình chiếu ngoại tuyến.

![Ba lần đọc cùng một báo cáo, kèm ca cố ý dùng hash sai](submission/evidence/ci-50508472566/restart-replay.png)

*Ảnh trích từ video minh chứng. Để đọc đầy đủ mã SHA-256, xem ba tệp JSON của lần chạy Compose trong bảng trên.*

## Diễn tập AWS Academy ngày 01/12/2026

Trong [lượt 46622539923](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/46622539923), Argo CD báo Healthy lúc 10:08:01 UTC. Một giây sau API trả 503. Đến 10:08:51, smoke đọc lại được cùng báo cáo. [Log triển khai](../docs/minh-chung-nt548/46622539923/deploy-excerpt.txt) ghi **49 giây tính từ khi bắt đầu hoàn tác**. Cần đo riêng khoảng gián đoạn người dùng quan sát được.

## Các đợt nghiệm thu trước đó

Những bảng dưới đây lưu kết quả của các phiên bản cũ để đối chiếu. Mỗi lượt có bộ ID và revision riêng.

### Kiểm tra được ghi nhận

| Phép kiểm | Kết quả |
|---|---|
| Jest trong image build Linux | 1.446 bài kiểm thử đạt, 22 bài tích hợp Graph được bỏ qua theo cấu hình mặc định của repo. |
| Terraform 1.12.2 | `fmt -check` và `validate` đạt. AWS provider được khóa trong `ops/terraform/.terraform.lock.hcl`. |
| GitHub Actions | Hai workflow qua `actionlint`. |
| Ansible | Playbook K3s qua `ansible-playbook --syntax-check`. |
| Checkov | 3 kiểm tra IaC đạt. Mẫu kiểm thử có SSH mở cho mọi IPv4 bị CKV_AWS_24 từ chối. |
| Docker Compose | Build thành công và khởi tạo PostgreSQL. Frontend, backend, PostgreSQL và mô hình đạt health check. Tạo báo cáo `27d1072c-9b62-407c-895c-a2f9173aa933` qua API và đọc lại thành công sau khi khởi động lại backend. |
| Trình duyệt | Mở báo cáo mới trên Chromium và bấm **Suggest defect group**. Giao diện hiển thị **Dimensional defect** và phiên bản mô hình `7a2e069ac51d9c5b`. |
| Trivy | Ba image frontend, backend và mô hình đạt cổng CRITICAL có bản vá sau khi cập nhật gói runtime bị phát hiện. |
| Kubernetes | Manifest render bằng Kustomize. Node K3s v1.33.5+k3s1 đã báo `Ready` trên cụm local. |
| Argo CD và PostgreSQL | Đã tạo báo cáo mới trên K3s rồi đọc lại đúng ID sau khi thay Pod PostgreSQL. PVC 3 GiB vẫn `Bound`. |
| Rollback GitOps | Smoke test chặn bản có HTTP 503 dù Argo CD báo `Healthy`. `git revert` đưa ứng dụng về `Synced / Healthy` và khôi phục kiểm tra báo cáo, mô hình sau 43,7 giây. |
| Prometheus và Grafana | Dashboard `nt548-8d` có ba biểu đồ. Chuỗi số liệu của API báo cáo ghi nhận HTTP 503 trong lúc diễn tập lỗi và HTTP 200 sau khi khôi phục. |
| MLOps, mô hình phân loại | F1-macro 1,00 trên 15 ca kiểm thử mô phỏng, 5 ca mỗi lớp. Tập huấn luyện gồm 48 ca. Ngưỡng phát hành 0,70. |
| MLOps, mô hình đối chứng | F1-macro 0,167. Quy trình huấn luyện trả mã 2 do không đạt ngưỡng. |

Điểm F1 trên dữ liệu mô phỏng dùng để kiểm chứng quy trình phát hành. Báo cáo chất lượng trên dữ liệu vận hành cần một bộ đánh giá riêng.

### Lượt diễn tập GitOps đã nghiệm thu

| Giai đoạn | Revision của repo GitOps local | Kết quả |
|---|---|---|
| Bản tốt | `a255649ec3ff22ff1577d810d60090477b6e43f8` | Đọc được báo cáo mới `faf13532-14e7-4672-b6f2-3315d2cd3892` sau khi thay Pod PostgreSQL. |
| Bản lỗi | `f52c73b5269956652b4e7e495764bb4f2ada5e9a` | API của chính báo cáo đó trả HTTP 503. |
| Bản hoàn tác | `f5db9569cd4583ebee22baf8597f12a883e7fe3f` | Cùng ID báo cáo đọc được và API gợi ý trả phiên bản mô hình `7a2e069ac51d9c5b`. |

Thời gian 43,7 giây được đo từ lúc bắt đầu `git revert` tới khi smoke test của revision hoàn tác trả kết quả thành công. Script ghi bằng chứng lượt chạy vào `ops/.local/gitops-evidence.json`.

### Phạm vi nghiệm thu local

Đợt local sử dụng Docker, K3s, dữ liệu mẫu và cấu hình mô phỏng LLM. Mô hình gợi ý được huấn luyện và phục vụ riêng bằng scikit-learn. Kết quả triển khai thật được ghi ở phần AWS Academy bên dưới.

### Nghiệm thu trên AWS Academy

| Phép kiểm | Kết quả |
|---|---|
| Quyền và tín dụng trước triển khai | Profile `nt548` xác thực được với lab ở `us-east-1`. Learner Lab hiển thị 0/50 USD đã sử dụng. `RunInstances` và `CreateVpc` trả `DryRunOperation` trước khi tạo. |
| Terraform | Plan và apply tạo 8 tài nguyên. Một EC2 `t3.large`, ổ gp3 mã hóa 30 GiB, IMDSv2 và tín dụng CPU Standard. Máy dùng `LabInstanceProfile` do lab cấp. |
| Ansible và K3s | 28 tác vụ hoàn tất, 0 lỗi. K3s và dịch vụ Git nội bộ hoạt động. Quản trị EC2 qua Systems Manager. |
| CI GitHub-hosted | 1.446 bài Jest đạt, 22 bài Graph được bỏ qua theo cấu hình; phần hạ tầng và MLOps đều đạt. Job ứng dụng dựng Compose, kiểm tra API, quét Trivy và xuất ba image. |
| GHCR | Ba image đã quét được đẩy lên registry riêng. Kiểm tra lấy token kéo image ẩn danh trả HTTP 401 cho cả ba. Digest nằm trong artifact `nt548-registry-evidence`. |
| GitOps trên EC2 | Runner nhận artifact của chính workflow, nhập image vào containerd, tạo commit manifest và đợi Argo CD đồng bộ. Lượt triển khai thành công `46178539698`. |
| Dữ liệu bền và giao diện | Báo cáo mới `a5e47e09-9383-4fd2-bb97-f571fe7b270c` đọc lại được sau lần thay Pod PostgreSQL và sau rollback. Chromium mở từ tunnel SSM và hiển thị gợi ý cùng phiên bản `7a2e069ac51d9c5b`. |
| Phục hồi tự động | Lượt `46179603498` phát hiện HTTP 503 ở API báo cáo và phục hồi bằng `git revert` trong **49 giây**. Revision hoàn tác đạt `Synced / Healthy`. |
| Quan sát trên AWS | Grafana hiển thị 3 panel. Trong cửa sổ 31 mẫu truy vấn cách nhau 5 giây, Prometheus ghi nhận HTTP 200 trước lỗi, HTTP 503 khi bản lỗi hoạt động và HTTP 200 sau khi phục hồi. Các mẫu HTTP 502 xuất hiện trong lúc chuyển phiên bản. |

| Giai đoạn của GitOps trên AWS | Revision |
|---|---|
| Bản đã kiểm tra | `280b4838f78620e44f057186351a862742685326` |
| Bản cố ý gây lỗi | `a18771e81fb9ae151b60972efdf59c7b84056894` |
| Bản hoàn tác | `ba0d14d37c3ba3f7551614a1ea8eeff916e32ad5` |

Digest của ba image trong lượt `46179603498` dưới namespace `ghcr.io/duytran2525/nt548-8d-copilot`.

| Image | Digest |
|---|---|
| `eightd-frontend` | `sha256:c7cdf33c5315a3df41b394ed13f5a2d950ca024c1f5f3a22174693bed669776d` |
| `eightd-backend` | `sha256:87cfc8d5b3e454b09e59e8ed94c53ef43fcf2e44e69846ac79f8bcf9546551e3` |
| `eightd-model` | `sha256:735e53b6782473cefa5b418fc5d8065c8d05c4f683cddcd656576e43a7f184f2` |

- [Lượt triển khai thành công](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/46178539698)
- [Lượt phát hành image và diễn tập rollback](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/46179603498)
- [Hướng dẫn mở lại môi trường và chạy demo](ACADEMY.md)
