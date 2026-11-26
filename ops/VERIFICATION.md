# Minh chứng kiểm thử local · NT548.R12

## Kiểm tra được ghi nhận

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

## Lượt diễn tập GitOps đã nghiệm thu

| Giai đoạn | Revision của repo GitOps local | Kết quả |
|---|---|---|
| Bản tốt | `a255649ec3ff22ff1577d810d60090477b6e43f8` | Đọc được báo cáo mới `faf13532-14e7-4672-b6f2-3315d2cd3892` sau khi thay Pod PostgreSQL. |
| Bản lỗi | `f52c73b5269956652b4e7e495764bb4f2ada5e9a` | API của chính báo cáo đó trả HTTP 503. |
| Bản hoàn tác | `f5db9569cd4583ebee22baf8597f12a883e7fe3f` | Cùng ID báo cáo đọc được và API gợi ý trả phiên bản mô hình `7a2e069ac51d9c5b`. |

Thời gian 43,7 giây được đo từ lúc bắt đầu `git revert` tới khi smoke test của revision hoàn tác trả kết quả thành công. Script ghi bằng chứng lượt chạy vào `ops/.local/gitops-evidence.json`.

## Phạm vi nghiệm thu

Các phép thử sử dụng Docker, K3s local, dữ liệu mẫu và cấu hình mô phỏng LLM của ứng dụng. Mô hình gợi ý được huấn luyện và phục vụ riêng bằng scikit-learn. Terraform, Ansible và workflow GitHub được kiểm tra cấu hình. Chưa chạy playbook trên EC2, áp dụng Terraform lên AWS hoặc chạy workflow bằng GitHub-hosted runner.
