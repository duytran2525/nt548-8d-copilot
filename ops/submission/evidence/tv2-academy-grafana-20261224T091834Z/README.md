# 8D Copilot · Nhóm 4 · Grafana trên AWS Academy TV2

**Kết quả ngày 22/12/2026** — Lần thử E đạt hai ngưỡng cảnh báo và kiểm tra phục hồi. Trong lần rollback D, Reports API cũng chuyển từ HTTP 200 sang 503 rồi về 200. Để trình bày, dùng ảnh [tổng quan](grafana-overview.png), [rollback D](grafana-rollback.png) và [cảnh báo E](grafana-alert.png) cùng bảng thời gian dưới đây.

## Nguồn và phạm vi

Ảnh chụp ngày 24/12/2026 từ Grafana `nt548-8d` trên EC2 TV2, qua `pwsh -File ops/scripts/academy-tunnel.ps1 -Service Grafana`. Tất cả mốc giờ dùng UTC. Ảnh giữ nguyên kích thước và nội dung khi chuyển JPEG sang PNG. Thời điểm lưu và SHA-256 nằm trong [run.json](run.json). Khi kiểm tra hash của hai tệp JSON, dùng bản lưu trong Git với ký tự xuống dòng LF.

- Nhánh `nt548/8d-devops` và [GitHub Actions 51095761185](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/51095761185) cùng SHA `13a867d628d692a778716adcf7db0bd21ace97d9`. Đã đối chiếu với `release.json` của GitOps nội bộ.
- GitOps sau D là `28b6be3d1e19da98849edd39b00a6d6e6281e183`. Sau E, HEAD nội bộ và Argo CD cùng ở `294d4472e27221746c1ea1d05571ed81f520faae`. Các revision trước và trong thử lỗi có trong JSON.
- Ngày 24/12 lúc 09:20 UTC, SSM Online, Argo CD Synced/Healthy, K3s có 9/9 pod Ready, Prometheus có 4/4 target up. Grafana dùng nguồn mặc định `eightd-prometheus` trỏ tới Service Prometheus trong cụm. Tám truy vấn panel khớp dashboard đã đóng băng. Toàn bộ 120 cặp thời gian và mã HTTP của D, E khớp giữa Prometheus trực tiếp và proxy Grafana.

## Ảnh và cửa sổ đo UTC

Các dòng đầu đo ngày **22/12/2026**. Chỉ dòng cuối đo ngày **24/12/2026**.

| Ảnh | Giờ UTC | Cách đọc |
|---|---|---|
| [Tổng quan](grafana-overview.png) | 15:03–15:39:30 | Tám panel. Hai đợt lỗi ở bên phải tương ứng D và E. |
| [HTTP probe success](grafana-http-probes.png) | 15:30–15:40 | Hai lần probe Reports API về 0. Các đường có thể chồng nhau. |
| [HTTP response time](grafana-http-response-time.png) | 15:30–15:40 | Thời gian probe theo ba check, gồm cả phản hồi lỗi. |
| [Reports API · rollback D](grafana-rollback.png) | 15:30–15:36 | Tooltip 503 lúc 15:33:45 là điểm hiển thị Grafana. Mẫu 503 đầu tiên nằm ở bảng dưới. |
| [Request rate](grafana-request-rate.png) | 15:21–15:39:30 | RPS theo route, cửa sổ 1 phút. Đỉnh reports khoảng 2,2 req/s. |
| [Backend p95](grafana-p95-latency.png) | 15:01–15:29 | Histogram 2 phút. Đỉnh suggest khoảng 243 ms. |
| [HTTP 5xx error ratio](grafana-error-ratio.png) | 15:08:30–15:13 | 0% tại các điểm có dữ liệu. Truy vấn tỷ lệ không trả chuỗi trong D và E. Dùng mã probe cho hai sự cố. |
| [8D analysis outcomes](grafana-analysis-outcomes.png) | 15:24–15:28 | Counter analyzed có giá trị 1 và 2 ở các đoạn có dữ liệu. Không cộng dồn qua khoảng trống. |
| [8D analysis duration p95](grafana-analysis-duration-p95.png) | 15:25–15:33 | Histogram 5 phút, p95 ước tính khoảng 950 ms khi có mẫu. |
| [Reports API · lần thử E](grafana-alert.png) | 15:36–15:40 | Chín scrape HTTP 503 rồi trở lại 200. Cửa sổ này tách biệt với D. |
| [Reports API · 24/12](grafana-reports-api.png) | 09:20–09:24 | 48/48 scrape HTTP 200 sau khi mở lab. Không suy rộng cho thời gian khởi động. |

## NT548ReportsDown

| Kịch bản | 503 đầu tiên | Nhận firing | Trễ firing ≤ 30 s | 200 phục hồi | Nhận resolved | Trễ resolved ≤ 60 s |
|---|---|---|---:|---|---|---:|
| D | 15:33:16.952 | 15:33:36.564804 | 19,613 s | 15:33:46.952 | 15:33:56.557998 | 9,606 s |
| E | 15:37:16.952 | 15:37:36.537626 | 19,586 s | 15:38:01.952 | 15:38:06.539357 | 4,587 s |

[Prometheus](prometheus-alert-summary.json) lưu các scrape gốc của `probe_http_status_code{job="eightd-http",check="reports-api"}`, `probe_success`, `up` và các lần đánh giá `ALERTS`. Truy vấn tức thời với range vector 361 giây và 241 giây tại cuối mỗi cửa sổ giữ nguyên timestamp. D có 6/72 mẫu 503, E có 9/48. Tất cả có `up=1`. Dữ liệu panel trong run.json được đối chiếu riêng bằng query_range bước 5 giây. Không điền 0 cho khoảng trống.

[Receiver](alert-receiver-events.json) chứa bốn sự kiện đã lọc từ stdout của container alert-receiver trước khi EC2 khởi động lại. Bộ nhớ /events hiện tại chỉ còn sự kiện phiên mới. Ghép theo alertname, check, startsAt và đối chiếu lần đầu ALERTS chuyển firing. Lấy receivedAt trừ mẫu 503 đầu tiên cho firing và trừ mẫu 200 đầu sau chuỗi 503 cho resolved. [Hồ sơ E](../tv2-academy-20261222T145109Z/E/verification.json) xác nhận cùng hai mốc nhận và kiểm tra strict thành công lúc 15:38:09.155.

**Ba phép đo độc lập của D.** [Workflow](../tv2-academy-20261222T145109Z/D/verification.json) mất **40 giây** từ khi bắt đầu git revert lúc 15:33:18 đến khi xác minh thành công lúc 15:33:58. [Client 1 Hz](../tv2-academy-20261222T145109Z/D/continuity.jsonl) ghi **45 giây lỗi gián đoạn** từ 15:33:07.630 đến phục hồi ổn định lúc 15:33:52.630, với 37 phản hồi 503 trong 301 mẫu và một mẫu không có HTTP trước đợt lỗi. Probe 5 giây ghi khoảng **30 giây** giữa 503 đầu và 200 kế tiếp. Các độ trễ thông báo được tính riêng trong bảng.

Prometheus cấu hình lưu 24 giờ hoặc 512 MB trên emptyDir. Dữ liệu cũ vẫn đọc được lúc thu thập và có thể bị xóa theo cơ chế lưu trữ. Không chạy thêm tải, thử lỗi, triển khai hoặc thay đổi cấu hình.
