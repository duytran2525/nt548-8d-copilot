## Minh chứng Lab 3

## Gửi thật đến Slack và Gmail

[Job 151463955763](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/49233870129/job/151463955763) chạy trên [commit 936d7d0](https://github.com/duytran2525/nt548-8d-copilot/commit/936d7d08739ace4f76fe5587f293ec45364a9567) với `send_external=true`. Toàn bộ job hoàn tất trong 5 phút 13 giây, bao gồm cả bước xóa cụm. [Nhật ký của bộ thử](live-checks.json) dùng UTC. Các bảng dưới đây dùng giờ Việt Nam ngày 14/12/2026.

| Giờ | Quan sát |
| --- | --- |
| 14:20:00 | Ba target UP. Gateway trả HTTP 200 cho báo cáo số 8. |
| 14:20:42 | Sau khi dừng classifier, gateway trả HTTP 503. |
| 14:21:02 | Prometheus báo `NT548HighErrorRate` ở trạng thái Firing, Alertmanager ghi nhận active. |
| 14:21:03 | Kênh riêng `#nt548-alerts` nhận tin firing. |
| 14:21:06 | Mỗi kênh có một yêu cầu gửi thành công. |
| 14:21:10 | Gateway trả HTTP 200 và đúng nội dung của báo cáo ban đầu. |
| 14:21:14 | Ba target đều UP trở lại. |
| 14:21:38 | Prometheus báo inactive. Slack nhận tin resolved. |
| 14:21:42 | Mỗi kênh có tổng cộng hai yêu cầu gửi thành công. |

Ảnh dưới đây được chụp tại nơi nhận. Dòng cuối trong log yêu cầu đối chiếu thêm với nơi nhận vì bộ đếm của Alertmanager chỉ đo kết quả yêu cầu gửi. Resend hiển thị `Delivered` cho cả hai thư và cả hai tiêu đề đều xuất hiện trong Hộp thư đến của Gmail lúc 14:21. Gmail hiển thị giờ đến phút.

### Kênh Slack

![NT548 Alertmanager thông báo firing và resolved trên kênh nt548-alerts](live-slack.jpg)

Nội dung tin resolved giữ lại tỷ lệ 14,06% trong mô tả của cảnh báo. Trạng thái phục hồi được xác nhận bằng HTTP 200, ba target UP và kết quả truy vấn inactive.

### Hộp thư đến

![Hai thư có tiêu đề firing NT548HighErrorRate và resolved NT548HighErrorRate](live-gmail.jpg)

## Thử nghiệm nội bộ

Phần 4.1 và hai dashboard trong báo cáo Word dùng artifact `nt548-lab3-evidence` của [job 151434253376](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/49224714720/job/151434253376), commit [972c97f](https://github.com/duytran2525/nt548-8d-copilot/commit/972c97fb12d5e49c2cabf388db537ff0b6e4502d). [checks.json](checks.json) lưu mốc UTC. Thời gian trong bảng dưới là giờ Việt Nam ngày 14/12/2026.

| Giờ | Kiểm tra | Kết quả |
| --- | --- | --- |
| 13:11:51 | HTTPS qua Cilium | Prometheus, Alertmanager và Grafana đều phản hồi |
| 13:11:55 | ServiceMonitor | gateway, reports và classifier đều UP |
| 13:11:59 | Hai dashboard | Cả 8 truy vấn có dữ liệu |
| 13:12:33 | Đọc báo cáo khi classifier đã dừng | HTTP 503 |
| 13:12:52 | Nhận thông báo firing | Webhook thử Slack và SMTP nội bộ đã nhận |
| 13:12:53 | Kiểm tra qua API sau lần nhận | Prometheus báo firing, Alertmanager báo active |
| 13:12:57 | Đọc lại báo cáo và trạng thái target | HTTP 200, cùng ID 8, cả ba target UP |
| 13:13:21 | Kiểm tra trạng thái cảnh báo | inactive |
| 13:13:22 | Nhận thông báo resolved | Cả hai kênh thử nghiệm đã nhận |

Thời điểm truy vấn API có thể muộn hơn thời điểm thông báo đến vì bộ kiểm thử đọc trạng thái theo chu kỳ. Bộ nhận SMTP đặt trong cụm. Endpoint HTTP tương thích với nội dung webhook Slack. Lượt này chưa gửi ra Slack hoặc hộp thư bên ngoài.

### Đối chiếu thêm với bộ đếm của Alertmanager

[Lượt kiểm tra bổ sung](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/49225691108/job/151437438099) chạy trên commit `4df4403` với `send_external=false`. [Log kiểm tra bổ sung](delivery-checks.json) ghi nhận trên mỗi kênh một yêu cầu gửi thành công khi phát cảnh báo và tổng cộng hai yêu cầu sau khi hết lỗi. Các biên nhận nội bộ khớp với số liệu này. Bộ kiểm tra lấy số lần thử trừ số lần thất bại theo từng integration.

### Hình 1. Tài nguyên và Pod

![Grafana hiển thị CPU, RAM và số Pod của namespace eightd giảm từ bốn xuống ba rồi khôi phục](nt548-cluster.png)

### Hình 2. Sức khỏe ứng dụng

![Grafana hiển thị HTTP 503 tăng khi classifier không còn replica sẵn sàng](nt548-eightd.png)
