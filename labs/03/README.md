# NT548.R12 – Lab 3. Giám sát microservices trên Kubernetes

Bài thực hành dùng ứng dụng mẫu xử lý báo cáo 8D. Mỗi lần đọc báo cáo 8, `gateway` gọi `reports` để lấy mô tả lỗi và `classifier` để phân loại. Ba dịch vụ chạy trong ba Deployment riêng, mỗi dịch vụ có Service và cổng `http`. Pod `traffic` gọi API đều đặn để tạo dữ liệu. Toàn bộ bài chạy trên cụm kind tạm, độc lập với AWS Academy và dữ liệu của đồ án.

## Kết quả và bài nộp

- [Báo cáo Word theo mẫu](../reports/NT548-Lab-03-Bao-cao.docx) và [minh chứng](evidence/).
- [Lượt gửi thật ngày 14/12/2026](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/49233870129) đã đạt. Prometheus báo `Firing` sau 20 giây kể từ lần đầu bộ thử ghi nhận HTTP 503. [Kênh Slack](evidence/live-slack.jpg) và [Hộp thư đến Gmail](evidence/live-gmail.jpg) đều có hai thông báo `firing` và `resolved`. [Log gửi thật](evidence/live-checks.json) lưu mốc thời gian, phản hồi API và bộ đếm của Alertmanager.
- [Lượt thử nội bộ ngày 14/12/2026](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/49224714720) dựng cụm, xác thực HTTPS trên ba hostname, kiểm tra 3/3 target UP và đọc dữ liệu của 8/8 panel. Lỗi HTTP 503 làm `NT548HighErrorRate` chuyển sang Firing. Sau khi khôi phục, API trả HTTP 200 với cùng báo cáo số 8. Hai đầu nhận nội bộ nhận đủ cả firing và resolved.

## Chạy bằng GitHub Actions

1. Mở [NT548 Lab 3 monitoring](https://github.com/duytran2525/nt548-8d-copilot/actions/workflows/nt548-lab3.yml), chọn **Run workflow** trên nhánh `nt548/8d-devops`. Giữ `send_external` ở trạng thái tắt khi thử nội bộ.
2. Xem bước cài đặt để kiểm tra phiên bản Helm, Pod, Ingress, ServiceMonitor và PrometheusRule. Bước kiểm thử truy cập qua TLS, đọc kết quả PromQL, gây lỗi, kiểm tra thông báo và khôi phục dịch vụ.
3. Tải artifact `nt548-lab3-evidence` để xem `checks.json` và ảnh hai dashboard. Cụm bị xóa cuối job. Muốn tự mở các giao diện, chạy trên máy Linux theo phần dưới.

Mặc định workflow dùng chế độ `test`. Alertmanager gửi email qua SMTP nội bộ và gửi nội dung Slack tới HTTP endpoint mô phỏng Incoming Webhook. Chỉ các thông báo của bài thực hành có nhãn `lab=nt548` mới đi vào hai kênh. Phần gửi ra Slack và hộp thư bên ngoài có hướng dẫn riêng ở câu 4.

## Chuẩn bị môi trường Linux

Dùng Ubuntu 24.04 x86-64 với Docker Engine đang chạy, quyền chạy container kind, cổng loopback 8443 còn trống, Python 3.10+, curl, kubectl, Helm 3.18.6 và kind 0.30.0. Máy cần truy cập được GitHub, PyPI, các kho Helm và registry container. Trên Windows có thể dùng máy ảo Linux hỗ trợ eBPF hoặc chạy thẳng workflow. Thực hiện lệnh sau từ thư mục gốc repo trong Bash.

```bash
git switch nt548/8d-devops
cd labs/03
docker info >/dev/null
kubectl version --client
helm version --short
kind version
export KUBECONFIG="$PWD/../.local/lab3/kubeconfig"
bash up.sh test
python3 verify.py test
```

`up.sh` tạo cụm mới tên `nt548-lab3`. Chạy một lần cho mỗi cụm. Có thể chạy lại `verify.py` sau khi lượt thử trước đã khôi phục. Thư mục `labs/.local/lab3` nằm ngoài Git. Chỉ chia sẻ thư mục con `evidence`, giữ riêng kubeconfig và thông tin đăng nhập.

## Câu 1. Cài bộ giám sát

| Thành phần | Phiên bản | Cấu hình |
| --- | --- | --- |
| Kubernetes trên kind | v1.33.4, image khóa theo digest | [kind.yaml](kind.yaml) |
| Cilium | 1.18.5 | [cilium.yaml](cilium.yaml) |
| cert-manager | v1.18.2 | [ingress.yaml](ingress.yaml) |
| kube-prometheus-stack | 77.12.0, release `lab3` | [values.yaml](values.yaml) |

[up.sh](up.sh) cài chart vào namespace `monitoring`. Prometheus Operator quản lý Prometheus và Alertmanager. Node Exporter cung cấp số liệu của máy, kube-state-metrics cung cấp trạng thái đối tượng Kubernetes, kubelet cung cấp dữ liệu cAdvisor. Dashboard và rule mặc định của chart tắt để dễ kiểm tra các thành phần tự xây dựng.

```bash
helm list -A
kubectl -n monitoring get deploy,ds,sts,pod
kubectl -n kube-system exec ds/cilium -- cilium-dbg status --brief
```

## Câu 2. Kiểm tra HTTPS qua Cilium

Cụm tắt CNI mặc định và kube-proxy. [Cilium](https://docs.cilium.io/en/stable/network/servicemesh/ingress/) đảm nhiệm CNI, thay kube-proxy và xử lý Ingress qua Envoy. NodePort 30443 của Service dùng chung ánh xạ tới `127.0.0.1:8443`. [ClusterIssuer tự ký](https://cert-manager.io/docs/configuration/selfsigned/) cấp một chứng chỉ có ba DNS SAN. Cả ba hostname dùng Secret `lab3-tls`.

```bash
kubectl get clusterissuer lab3-selfsigned
kubectl -n monitoring get certificate,ingress
for ui in prometheus alertmanager grafana; do
  host="$ui.nt548.test"
  curl -sS --cacert ../.local/lab3/tls.crt --resolve "$host:8443:127.0.0.1" \
    -o /dev/null -w "$host  HTTP %{http_code}\n" "https://$host:8443/"
done
```

Kết quả ở đường dẫn gốc có thể là 200 hoặc chuyển hướng tới giao diện đăng nhập. `verify.py` kiểm tra thêm endpoint sẵn sàng và dữ liệu API, có xác minh tên máy và chứng chỉ. Để xem trong trình duyệt trên máy chạy Docker, thêm tạm dòng sau vào tệp hosts.

```text
127.0.0.1 prometheus.nt548.test alertmanager.nt548.test grafana.nt548.test
```

Mở [Prometheus](https://prometheus.nt548.test:8443), [Alertmanager](https://alertmanager.nt548.test:8443) và [Grafana](https://grafana.nt548.test:8443). Trình duyệt có thể cảnh báo vì chứng chỉ tự ký. Đối chiếu dấu vân tay bằng `openssl x509 -in ../.local/lab3/tls.crt -fingerprint -sha256 -noout` trước khi chấp nhận trên máy lab. Tên đăng nhập Grafana là `admin`. Chỉ chạy lệnh dưới trên terminal riêng, ngoài phiên ghi hình, để lấy mật khẩu ngẫu nhiên.

```bash
kubectl -n monitoring get secret lab3-grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d
```

## Câu 3. Đối chiếu target và dữ liệu ứng dụng

[ServiceMonitor](monitor.yaml) mang nhãn `release: lab3`. Prometheus chọn ServiceMonitor theo nhãn này. ServiceMonitor chọn các Service có `observe: eightd` trong namespace `eightd` và lấy `/metrics` trên cổng `http` mỗi 5 giây. [Mã ứng dụng](app/service.py) loại trừ `/healthz` và `/metrics` khỏi số request nghiệp vụ.

```bash
kubectl -n monitoring get servicemonitor eightd --show-labels
kubectl -n eightd get svc -l observe=eightd
kubectl -n eightd logs deploy/traffic --tail=10
```

Mở **Status → Target health** và tìm `serviceMonitor/monitoring/eightd`. Ba target phải ở trạng thái UP. Dùng PromQL sau để kiểm tra lần lượt tình trạng thu thập, lưu lượng theo mã HTTP và độ trễ p95.

```promql
up{namespace="eightd"}
sum by (service,code) (rate(eightd_http_requests_total{namespace="eightd"}[30s]))
histogram_quantile(0.95, sum by (service,le) (rate(eightd_http_request_duration_seconds_bucket{namespace="eightd"}[1m])))
```

## Câu 4. Luật cảnh báo và phép thử lỗi

[PrometheusRule](monitor.yaml) cũng có nhãn `release: lab3`. Mỗi luật có điều kiện, thời gian chờ, mức độ, tiêu đề và mô tả.

| Luật | Điều kiện | Duy trì | Mức độ |
| --- | --- | --- | --- |
| NT548GatewayUnavailable | Không còn target gateway hoặc không lấy được metrics | 30 giây | critical |
| NT548HighErrorRate | Tỷ lệ 5xx vượt 10% với ít nhất 10 request trong cửa sổ 30 giây | 15 giây | critical |
| NT548GatewaySlow | p95 của gateway vượt 750 ms | 1 phút | warning |

[verify.py](verify.py) giảm số replica của `classifier` từ 1 xuống 0. Gateway vẫn trả metrics nhưng việc đọc báo cáo chuyển từ HTTP 200 sang 503. Bộ kiểm tra đợi `NT548HighErrorRate` ở trạng thái Firing và Alertmanager báo active, rồi kiểm tra biên nhận trên cả hai kênh thử nghiệm. Khối `finally` khôi phục replica. Sau khi API trả lại đúng báo cáo và alert hết hiệu lực, hai kênh phải nhận tiếp thông báo resolved.

```bash
kubectl -n monitoring get prometheusrule eightd -o yaml
kubectl -n monitoring logs deploy/receiver
cat ../.local/lab3/evidence/checks.json
```

### Kiểm tra ba luật độc lập với Kubernetes

Trên máy có Python, PyYAML và `promtool` 3.6.0 trong PATH, chạy `python3 tests/test_rules.py` từ thư mục `labs/03`. Script trích trực tiếp `spec.groups` trong [monitor.yaml](monitor.yaml), kiểm tra cú pháp rồi chạy bốn ca bằng chuỗi thời gian mô phỏng.

- Target gateway mất liên tục 30 giây.
- Nhiều phản hồi 503 trong cùng cửa sổ thời gian.
- Ít hơn 10 yêu cầu trong 30 giây, tránh phát cảnh báo khi mẫu quá ít.
- Độ trễ p95 cao liên tục trong một phút.

Kết quả mong đợi gồm `SUCCESS: 3 rules found` và `SUCCESS`. Ca thử trên cụm dùng HTTP thật cho luật tỷ lệ lỗi.

### Dùng Slack và email bên ngoài

Dùng Slack Incoming Webhooks và máy chủ SMTP hỗ trợ STARTTLS. Chỉ dùng kênh và địa chỉ nhận đã được phép. Không lưu thông tin đăng nhập vào mã, lịch sử lệnh, ảnh báo cáo hay `values.yaml`.

| Secret | Nội dung cần cấu hình |
| --- | --- |
| `SLACK_WEBHOOK_URL` | URL webhook của kênh Slack nhận cảnh báo |
| `SMTP_HOSTPORT` | Máy chủ và cổng SMTP, ví dụ `smtp.example.org:587` |
| `SMTP_USER` | Tài khoản xác thực với máy chủ SMTP |
| `SMTP_PASSWORD` | Mật khẩu ứng dụng do nhà cung cấp cấp cho tài khoản |
| `SMTP_FROM` | Địa chỉ người gửi mà tài khoản được phép dùng |
| `SMTP_TO` | Hộp thư nhận cảnh báo thử nghiệm |

Lượt đã nghiệm thu sử dụng [SMTP của Resend](https://resend.com/docs/send-with-smtp) với STARTTLS trên cổng 587 và khóa có quyền `Sending access`. Khi dùng [tên miền thử của Resend](https://resend.com/docs/knowledge-base/403-error-resend-dev-domain), đặt `SMTP_TO` là địa chỉ đăng ký Resend. Không cần dùng mật khẩu Gmail. Chế độ gửi thật chỉ chạy khi người thực hiện bật `send_external` trong lần chạy thủ công.

**Trên GitHub Actions**, lưu sáu giá trị trên dưới dạng repository secrets trong Settings → Secrets and variables → Actions. Chạy workflow thủ công, bật `send_external` khi muốn gửi thật. Nếu thiếu giá trị, bước cài đặt dừng trước khi tạo cụm. Hai bộ đếm yêu cầu gửi thành công của Alertmanager phải tăng khi phát cảnh báo và khi hết lỗi. Bằng chứng cuối cùng là thông báo đã đến kênh Slack và hộp thư nhận.

**Trên Linux**, dùng cụm mới và nhập các biến qua lời nhắc ẩn.

```bash
for key in SLACK_WEBHOOK_URL SMTP_HOSTPORT SMTP_USER SMTP_PASSWORD SMTP_FROM SMTP_TO; do
  read -rsp "$key " value
  printf '\n'
  export "$key=$value"
done
unset value
bash up.sh live
unset SLACK_WEBHOOK_URL SMTP_HOSTPORT SMTP_USER SMTP_PASSWORD SMTP_FROM SMTP_TO
python3 verify.py live
```

[notify.py](notify.py) ghi cấu hình vào Secret `lab3-alertmanager-config` và ghi riêng webhook, mật khẩu SMTP vào `lab3-notify`. [Alertmanager](https://prometheus.io/docs/alerting/latest/configuration/) đọc qua `api_url_file` và `auth_password_file`. Chế độ `live` không cài bộ nhận nội bộ. Xem Slack và hộp thư để xác nhận cả `firing NT548HighErrorRate` và `resolved NT548HighErrorRate`. Chụp thời gian nhận và tên cảnh báo, che địa chỉ và thông tin bí mật. Trạng thái Firing chỉ xác nhận điều kiện cảnh báo.

## Câu 5. Đọc dashboard Grafana

`up.sh` tạo hai ConfigMap từ JSON, gắn nhãn `grafana_dashboard=1`. Sidecar của Grafana nạp dashboard với nguồn dữ liệu Prometheus có UID `prometheus`. Trên **Dashboards**, mở từng bảng và chọn khoảng 5 phút gần nhất.

- [Kubernetes](dashboards/nt548-cluster.json) có biến `namespace`. Chọn `eightd` rồi thử `monitoring` để so sánh số lõi CPU, RAM đang dùng, số Pod và số Pod theo trạng thái.
- [8D](dashboards/nt548-eightd.json) hiển thị lưu lượng HTTP theo mã phản hồi, tỷ lệ 5xx, độ trễ p95 và số replica sẵn sàng. Đối chiếu thời điểm đường replica của classifier về 0 với đỉnh lỗi 5xx.

```bash
kubectl -n monitoring get configmap -l grafana_dashboard=1
```

## Khắc phục và dọn cụm

Nếu thiếu dữ liệu, xem `kubectl get pods -A`, `kubectl get events -A --sort-by=.lastTimestamp` và đợi đủ mẫu cho cửa sổ truy vấn. Nếu gián đoạn khi gây lỗi, chạy `kubectl -n eightd scale deploy/classifier --replicas=1`. Sau khi lưu minh chứng, xóa cụm lab và bỏ dòng hosts đã thêm.

```bash
kind delete cluster --name nt548-lab3
unset KUBECONFIG
```
