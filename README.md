# 8D Copilot · Đồ án NT548.R12

Xây dựng quy trình CI/CD theo GitOps, tích hợp DevSecOps và MLOps để triển khai 8D Copilot trên Kubernetes tại AWS Academy. 8D Copilot hỗ trợ kỹ sư chất lượng lập báo cáo xử lý lỗi sản xuất theo phương pháp 8D, từ mô tả sự cố và phân tích nguyên nhân đến xác minh biện pháp khắc phục. Kỹ sư đối chiếu bằng chứng và phê duyệt quyết định.

[Báo cáo PDF](ops/submission/NT548-8D-Copilot-Bao-cao.pdf) · [Slide PDF](ops/submission/NT548-8D-Copilot-Slide.pdf) · [PPTX](ops/submission/NT548-8D-Copilot-Slide.pptx) · [Hướng dẫn chạy demo](ops/README.md) · [Minh chứng nghiệm thu](ops/VERIFICATION.md) · [Hướng dẫn AWS Academy](ops/ACADEMY.md)

Nhóm 4 kế thừa ứng dụng 8D Copilot từ một cuộc thi hackathon. Phần thực hiện cho môn NT548 là quy trình DevOps trong `ops/`, `.github/workflows/`, `labs/` và các thay đổi ở backend phục vụ phát hành an toàn. Trên Compose, K3s và AWS Academy, nội dung D1–D8 do LLM mô phỏng tạo ra. Bản dùng OpenAI được mô tả riêng trong [OPENAI-DEMO.md](OPENAI-DEMO.md).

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
| Kiểm thử ứng dụng | 1.487 ca Jest đạt ở bản nghiệm thu `13a867d`. Cấu hình mặc định bỏ qua 22 ca tích hợp Graph. |
| Triển khai và lưu dữ liệu | Đã kiểm tra trên K3s local và AWS Academy. Báo cáo tạo qua API vẫn đọc được sau khi thay Pod PostgreSQL. |
| Cập nhật khi còn tác vụ | Ba lần thay Pod trên AWS Academy ngày 22/12/2026 đều đợi tác vụ xong. Báo cáo giữ nguyên SHA-256. |
| Diễn tập rollback | Smoke test phát hiện API trả HTTP 503. Trên AWS Academy ngày 22/12/2026, workflow hoàn tác và xác minh lại trong 40 giây. Máy khách ghi nhận 45 giây có lỗi ngắt quãng, tính từ phản hồi 503 đầu tiên. |
| Cảnh báo | Receiver nội bộ nhận firing sau 19,6 giây và resolved sau 4,6 giây trong lượt đo riêng. |
| Khôi phục dữ liệu | Bản sao PostgreSQL từ cụm k3d local đi qua S3 và được phục hồi trong 41 giây vào Docker cô lập. |
| Cổng phát hành mô hình | F1-macro đạt 1,00 trên 15 ca mô phỏng. Mô hình đối chứng đạt 0,167 và bị chặn ở ngưỡng 0,70. |

Điểm F1 mô tả kết quả trên dữ liệu mô phỏng. Điều kiện đo rollback và các lượt chạy CI được ghi trong [minh chứng nghiệm thu](ops/VERIFICATION.md).

## Các repo của nhóm

| Repo | Vai trò |
| --- | --- |
| [nt548-8d-copilot](https://github.com/duytran2525/nt548-8d-copilot) | Mã ứng dụng, CI/CD, minh chứng, báo cáo và slide của đồ án. |
| [nt548-8d-copilot-gitops](https://github.com/DungNguyen2203/nt548-8d-copilot-gitops) | Nguồn manifest, nhánh `gitops-demo`. Workflow Academy chép manifest từ đây vào Git nội bộ trên EC2. Argo CD theo dõi Git nội bộ đó. |
| [nt548-8d-copilot-infra](https://github.com/DungNguyen2203/nt548-8d-copilot-infra) | Bản tách riêng của Terraform và Ansible. Nguồn đang dùng để triển khai vẫn là `ops/` trong repo này. |
| [Lab 01](https://github.com/duytran2525/nt548-lab01-aws-iac), [Lab 02](https://github.com/duytran2525/nt548-lab02-cicd), [Lab 03](https://github.com/duytran2525/nt548-lab03-monitoring) | Bài nộp chính thức của ba bài thực hành. Thư mục `labs/` ở đây giữ lịch sử phát triển. |

Triển khai lên Academy cần người vận hành bấm chạy workflow. Push vào `nt548/8d-devops` chỉ chạy kiểm thử. Luồng phát hành qua AWS OIDC (`NT548 release`) là thiết kế dự phòng, chưa từng được bật.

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
