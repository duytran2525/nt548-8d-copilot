## Minh chứng Lab 3

Báo cáo Word dùng artifact `nt548-lab3-evidence` của [job 151434253376](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/49224714720/job/151434253376), commit [972c97f](https://github.com/duytran2525/nt548-8d-copilot/commit/972c97fb12d5e49c2cabf388db537ff0b6e4502d). [checks.json](checks.json) lưu mốc UTC. Thời gian trong bảng dưới là giờ Việt Nam ngày 14/12/2026.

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
