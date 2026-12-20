# Trình diễn 8D Copilot trên AWS Academy

[Báo cáo HTML](submission/NT548-8D-Copilot-Bao-cao.html) · [Bản Word](submission/NT548-8D-Copilot-Bao-cao.docx) · [Slide HTML](submission/NT548-8D-Copilot-Slide.html) · [Biên bản và GitHub Actions](VERIFICATION.md)

## Trước khi ghi lên AWS

Đọc [bàn giao và điều kiện nghiệm thu TV2](TV2-AWS-HANDOFF.md). PR #2 có minh chứng S3 thật với PostgreSQL nguồn trên k3d. Nhóm chưa nghiệm thu bản cập nhật này trên EC2. Kiểm tra thời gian và ngân sách hiện tại của Learner Lab, đúng state, tài khoản và phạm vi thao tác trước khi thay đổi tài nguyên.

## Mở lại môi trường

1. Mở Learner Lab, chọn **Start Lab**, đợi AWS chuyển xanh và cập nhật thông tin phiên ngắn hạn vào profile `nt548`. Vùng triển khai là `us-east-1`.
2. Kiểm tra EC2 báo `Online` trong Systems Manager, rồi kiểm tra runner `nt548-academy` báo online trong repo GitHub private. EC2 dùng `LabInstanceProfile` do bài lab cấp.
3. Khi bản nền và bước kiểm tra đầy đủ đã sẵn sàng theo tài liệu bàn giao, chạy thủ công workflow `NT548 Academy deployment` trên `nt548/8d-devops`. Biến repo `ENABLE_NT548_ACADEMY` phải bằng `true`. Dùng `simulate_fault=false` để triển khai tốt, rồi `simulate_fault=true` để diễn tập tự hoàn tác.

Pipeline ghi các revision vào `/srv/eightd/gitops` trên EC2. Argo CD đọc repo manifest qua dịch vụ Git nội bộ. Image được đóng gói thành artifact sau kiểm tra, phát hành vào GHCR private và lưu digest trong `nt548-registry-evidence`. Runner trên EC2 nhập chính image từ artifact của cùng lượt chạy vào K3s và kiểm tra kết quả qua lệnh giới hạn quyền. Quy trình Academy dùng quyền do lab cấp.

## Đối chiếu bản phát hành mới

Tại [PR tích hợp](https://github.com/duytran2525/nt548-8d-copilot/pull/2), GitHub Actions kiểm thử Compose, PostgreSQL, mô hình và quy tắc Prometheus trên runner tạm. Chỉ một lần chạy Academy đã triển khai và xác minh mới là bằng chứng trên EC2.

1. Trước khi chạy, kiểm tra nhánh đích và nhãn runner `nt548-academy`. Nếu có `NT548_GITOPS_REPOSITORY`, ghi nhận cả SHA nguồn manifest ở nhánh `gitops-demo` của repo đó.
2. Trong `nt548-app-evidence`, đối chiếu `evidence/model-metrics.json` lấy từ image với mã API trong các tệp `smoke*.json` của ca đạt. Tệp `smoke-mismatch.json` là ca âm phải bị từ chối. `nt548-model-baseline` chỉ chứa kết quả đối chứng.
3. Trong lượt Academy, `nt548-verified-images` mang theo `image-ids.json` và `model-metrics.json`. Job publish kiểm tra cả ba ID, đối chiếu metrics rồi tải lên GHCR. Job deploy nhận thêm `nt548-registry-digests.txt` và truyền `EIGHTD_RELEASE_ARTIFACT_DIR` cho `set-release.mjs`. Kết quả là `ops/k8s/release.json` ở repo GitOps nội bộ.
4. PR #2 đã có migration và helper. Trước khi nâng cấp, xác nhận DB có hàng gate, helper đã được cài trên node và có bản nền đã kiểm tra. Tại `caebf9b`, workflow chưa truyền tường minh ID và SHA-256 báo cáo cho script. Nếu thiếu ID, hash hoặc mã mô hình, script có thể chỉ kiểm tra nhanh. Hoàn thiện [các điều kiện chặn phát hành](TV2-AWS-HANDOFF.md) trước khi dùng kết quả làm minh chứng giữ báo cáo qua rollout.

## Mở ứng dụng và bảng điều khiển

Sau khi workflow báo triển khai thành công, chạy mỗi lệnh trong một terminal PowerShell 7 riêng tại thư mục gốc. Script dùng SSM để lấy địa chỉ dịch vụ trong cụm, rồi mở một đường hầm chỉ trên máy vận hành.

```powershell
pwsh -File ops/scripts/academy-tunnel.ps1 -Service Frontend
pwsh -File ops/scripts/academy-tunnel.ps1 -Service Grafana
pwsh -File ops/scripts/academy-tunnel.ps1 -Service Argo
```

- [Ứng dụng 8D Copilot](http://127.0.0.1:8089)
- [Dashboard Grafana](http://127.0.0.1:13000/d/nt548-8d)
- [Argo CD](https://127.0.0.1:8443)

Windows cần AWS CLI và plugin Session Manager chính thức. Script nhận plugin trên `PATH` hoặc tại `ops/.local/academy/ssm/bin`. `ops/.local/academy/resources.json` chứa đầu ra Terraform. Khóa SSH tạo riêng cho quản trị node cũng nằm trong thư mục được Git bỏ qua này. Giữ terminal tunnel mở trong lúc trình bày. Dùng `Ctrl+C` để kết thúc tunnel hoặc mở lại nếu phiên đóng.

## Tạo lại hạ tầng

Chuẩn bị cấu hình Terraform từ `ops/terraform/demo.tfvars.example`, đặt `academy_lab = true`, `region = "us-east-1"`, địa chỉ IPv4 của người vận hành ở dạng `/32`, và khóa **công khai**. Dùng `AWS_PROFILE=nt548`. Xem plan và tín dụng Learner Lab trước khi apply. Plan Academy tạo một EC2 `t3.large`, ổ gp3 30 GiB và mạng riêng cho demo. Giữ state cục bộ ngoài Git.

Nếu lưu state tại `ops/.local/academy/academy.tfstate` như trong lần triển khai đã nghiệm thu, xuất lại file cho script đường hầm từ thư mục gốc repo.

```powershell
terraform -chdir=ops/terraform output -json -state=../.local/academy/academy.tfstate |
    Set-Content ops/.local/academy/resources.json -Encoding utf8NoBOM
```

Node dùng Ubuntu 24.04. Với địa chỉ SSH có thể truy cập trực tiếp, chạy `ansible-playbook -i <inventory> -e academy_gitops=true ops/ansible/k3s.yml`. Khi quản trị qua Systems Manager, chuyển `ops/ansible` cùng `ops/scripts/cloud-smoke.py`, `ops/scripts/academy-node.sh` và `ops/scripts/academy-gate.sh` vào máy, giữ nguyên cấu trúc thư mục, cài `ansible-core` và chạy playbook qua inventory `localhost,` với `-c local`. Sau đó đăng ký runner Linux x64 với nhãn `nt548-academy` cho repo riêng. Chạy dịch vụ runner bằng tài khoản `eightd-ci` đã tạo bởi Ansible.

## Kiểm soát chi phí

Cấu hình demo dùng một node, tín dụng CPU Standard, một IPv4 gắn với máy và một ổ gp3. Sau buổi demo, chọn **End Lab** hoặc dừng EC2 để ngắt thời gian tính phí máy. Ổ lưu trữ tiếp tục dùng tín dụng trong lúc giữ dữ liệu. Khi khóa học hoặc nhu cầu dùng demo đã kết thúc, đối chiếu state để dọn tài nguyên của riêng đồ án.

- [Kiểm tra giá EC2](https://aws.amazon.com/ec2/instance-types/t3/)
- [Chi phí EBS](https://aws.amazon.com/ebs/pricing/)
- [Chi phí IPv4](https://aws.amazon.com/vpc/pricing/)
- [Kết nối bằng Session Manager](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-sessions-start.html)
