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

## Phạm vi nghiệm thu local

Đợt local sử dụng Docker, K3s, dữ liệu mẫu và cấu hình mô phỏng LLM. Mô hình gợi ý được huấn luyện và phục vụ riêng bằng scikit-learn. Kết quả triển khai thật được ghi ở phần AWS Academy bên dưới.

## Nghiệm thu trên AWS Academy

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
