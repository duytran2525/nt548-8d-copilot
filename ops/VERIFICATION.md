# Minh chứng kiểm thử local · NT548.R12

## Kiểm tra được ghi nhận

| Phép kiểm | Kết quả |
|---|---|
| Jest trong image build Linux | 1.446 bài kiểm thử đạt, 22 bài tích hợp Graph được bỏ qua theo cấu hình mặc định của repo. |
| Terraform 1.12.2 | `fmt -check` và `validate` đạt. AWS provider được khóa trong `ops/terraform/.terraform.lock.hcl`. |
| GitHub Actions | Hai workflow qua `actionlint`. |
| Ansible | Playbook K3s qua `ansible-playbook --syntax-check`. |
| Checkov | 3 kiểm tra IaC đạt. Mẫu kiểm thử có SSH mở cho mọi IPv4 bị CKV_AWS_24 từ chối. |
| Docker Compose | Build thành công và khởi tạo PostgreSQL. Frontend, backend, PostgreSQL và mô hình đạt health check. Smoke test đọc báo cáo và gọi dự đoán qua API 8D. |
| Trivy | Ba image frontend, backend và mô hình đạt cổng CRITICAL có bản vá sau khi cập nhật gói runtime bị phát hiện. |
| Kubernetes | Manifest render bằng Kustomize. Node K3s v1.33.5+k3s1 đã báo `Ready` trên cụm local. |
| MLOps, mô hình phân loại | F1-macro 1,00 trên 15 ca kiểm thử mô phỏng, 5 ca mỗi lớp. Tập huấn luyện gồm 48 ca. Ngưỡng phát hành 0,70. |
| MLOps, mô hình đối chứng | F1-macro 0,167. Quy trình huấn luyện trả mã 2 do không đạt ngưỡng. |

Điểm F1 trên dữ liệu mô phỏng dùng để kiểm chứng quy trình phát hành. Báo cáo chất lượng trên dữ liệu vận hành cần một bộ đánh giá riêng.

## Phạm vi nghiệm thu

Các phép thử sử dụng Docker và K3s local. Terraform được kiểm tra cấu hình mà không tạo tài nguyên AWS. Workflow được lưu trên nhánh đồ án và kiểm tra cú pháp local.
