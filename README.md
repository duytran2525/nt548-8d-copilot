# 8D Copilot · Đồ án NT548.R12

Xây dựng quy trình CI/CD theo GitOps, tích hợp DevSecOps và MLOps để triển khai 8D Copilot trên Kubernetes tại AWS Academy. 8D Copilot hỗ trợ kỹ sư chất lượng lập báo cáo xử lý lỗi sản xuất theo phương pháp 8D, từ mô tả sự cố và phân tích nguyên nhân đến xác minh biện pháp khắc phục. Kỹ sư đối chiếu bằng chứng và phê duyệt quyết định.

[Hướng dẫn chạy demo](ops/README.md) · [Minh chứng nghiệm thu](ops/VERIFICATION.md) · [Hướng dẫn AWS Academy](ops/ACADEMY.md)

## Phạm vi đồ án

| Hạng mục | Triển khai |
| --- | --- |
| Ứng dụng | Frontend React/Vite, backend SAP CAP, PostgreSQL và dịch vụ gợi ý nhóm lỗi. |
| Hạ tầng | Terraform cấp tài nguyên AWS, Ansible cấu hình K3s trên EC2. |
| CI và DevSecOps | GitHub Actions chạy Jest, build image Docker, kiểm tra hạ tầng bằng Checkov và quét image bằng Trivy. |
| CD và GitOps | Argo CD đồng bộ cấu hình triển khai. Smoke test kiểm tra API báo cáo và dịch vụ mô hình sau khi đồng bộ. |
| Giám sát và khôi phục | Prometheus và Grafana ghi nhận lỗi API. Lượt diễn tập dùng `git revert` để phục hồi phiên bản đã kiểm tra. |
| MLOps | Huấn luyện mô hình gợi ý nhóm lỗi, kiểm tra bằng F1-macro và chỉ tạo bản phát hành mô hình khi đạt ngưỡng. |

## Chạy demo trên máy

Cần Git, Node.js 22 và Docker với Compose. Chạy từ thư mục gốc của repo.

```powershell
node ops/scripts/setup-demo.mjs
docker compose --env-file .env.nt548.local -f compose.nt548.yml build backend frontend model
docker compose --env-file .env.nt548.local -f compose.nt548.yml up --no-build -d --wait --wait-timeout 240
node ops/scripts/smoke.mjs
```

Mở [8D Copilot local](http://127.0.0.1:8088), chọn một báo cáo mẫu và bấm **Suggest defect group** để xem nhóm lỗi được gợi ý và phiên bản mô hình. Xem các bước kiểm tra lưu báo cáo qua lần khởi động lại, chạy K3s và diễn tập rollback trong [hướng dẫn demo](ops/README.md). Để chạy frontend và backend riêng khi phát triển ứng dụng, xem [hướng dẫn chạy local](RUNNING-LOCAL.md).

## Kết quả nghiệm thu đã ghi nhận

| Kiểm tra | Kết quả |
| --- | --- |
| Kiểm thử ứng dụng | 1.446 ca Jest đạt. Cấu hình mặc định bỏ qua 22 ca tích hợp Graph. |
| Triển khai và lưu dữ liệu | Đã kiểm tra trên K3s local và AWS Academy. Báo cáo tạo qua API vẫn đọc được sau khi thay Pod PostgreSQL. |
| Diễn tập rollback | Smoke test phát hiện API trả HTTP 503. API phục hồi sau 43,7 giây trên cụm local và 49 giây trên AWS Academy. |
| Cổng phát hành mô hình | F1-macro đạt 1,00 trên 15 ca mô phỏng. Mô hình đối chứng đạt 0,167 và bị chặn ở ngưỡng 0,70. |

Điểm F1 mô tả kết quả trên dữ liệu mô phỏng. Điều kiện đo rollback và các lượt chạy CI được ghi trong [minh chứng nghiệm thu](ops/VERIFICATION.md).

## Cấu trúc mã nguồn

| Đường dẫn | Nội dung |
| --- | --- |
| `app/8D_hackathon_ui/` | Giao diện báo cáo 8D và gợi ý nhóm lỗi. |
| `srv/` và `db/` | Dịch vụ SAP CAP, nghiệp vụ báo cáo và mô hình dữ liệu. |
| `ops/docker/` và `compose.nt548.yml` | Image và môi trường demo Docker Compose. |
| `ops/terraform/`, `ops/ansible/` và `ops/k8s/` | Hạ tầng AWS, cấu hình K3s và manifest Kubernetes. |
| `ops/ml/` và `mock-data/` | Huấn luyện mô hình và dữ liệu mẫu. |
| `.github/workflows/` | Quy trình CI và triển khai. |

[Xem tài liệu nghiệp vụ, kiến trúc và kiểm thử](docs/INDEX.md).
