# Trình diễn 8D Copilot trên AWS Academy

- [Báo cáo đồ án](submission/NT548-8D-Copilot-Bao-cao.docx)
- [Slide trình bày](submission/NT548-8D-Copilot-Slide.pdf)
- [Kết quả nghiệm thu và link GitHub Actions](VERIFICATION.md)

## Mở lại môi trường

1. Mở Learner Lab, chọn **Start Lab**, đợi AWS chuyển xanh và cập nhật thông tin phiên ngắn hạn vào profile `nt548`. Vùng triển khai là `us-east-1`.
2. Kiểm tra EC2 báo `Online` trong Systems Manager, rồi kiểm tra runner `eightd-academy-tv2` báo **Idle** trong repo GitHub. EC2 dùng `LabInstanceProfile` do bài lab cấp.
3. Sau khi được duyệt, chạy `NT548 Academy deployment` trên `nt548/8d-devops` với `ENABLE_NT548_ACADEMY=true`. Khi Git nội bộ chưa có HEAD và cụm demo trống, chọn `release_mode=bootstrap` và `simulate_fault=false`. Những lần sau dùng `upgrade` cùng UUID và SHA-256 D1–D8 của báo cáo đã phân tích trên EC2. Chỉ bật `simulate_fault` trong buổi diễn tập được duyệt.

Pipeline ghi các revision vào `/srv/eightd/gitops` trên EC2. Argo CD đọc repo manifest qua dịch vụ Git nội bộ. Image được đóng gói thành artifact sau kiểm tra, phát hành vào GHCR private và lưu digest trong `nt548-registry-evidence`. Runner trên EC2 nhập chính image từ artifact của cùng lượt chạy vào K3s và kiểm tra kết quả qua lệnh giới hạn quyền. Quy trình Academy dùng quyền do lab cấp.

## Runner riêng của TV2

Job `deploy` của `nt548-academy.yml` chọn `[self-hosted, linux, x64, nt548-8d-tv2]`. Giữ nguyên runner `eightd-academy` của TV1 và nhãn `nt548-academy` cho các bài lab. Không thêm nhãn đó vào runner TV2, kể cả khi runner TV1 đang Offline.

Trên EC2 TV2, kiểm tra máy qua SSM và đối chiếu định danh EC2 trong state riêng của TV2 với cloud-init và DMI. Không in giá trị ra terminal. Sau khi đối chiếu, quản trị viên tạo tệp xác thực một lần bằng quyền root trên đúng máy. Lệnh dưới đây từ chối ghi đè tệp cũ.

```bash
set -euo pipefail
pin=/etc/eightd-academy-tv2.sha256
test ! -e "$pin"
test ! -L "$pin"
test -s /var/lib/cloud/data/instance-id
[[ "$(cat /var/lib/cloud/data/instance-id)" == "$(cat /sys/class/dmi/id/board_asset_tag)" ]]
( set -C; umask 022; sha256sum /sys/class/dmi/id/board_asset_tag > "$pin" )
```

Chủ repo kiểm tra tên và nhãn mới chưa được dùng, rồi cấp mã đăng ký ngắn hạn qua kênh riêng. Chạy `config.sh` bằng `eightd-ci` trong thư mục runner trên EC2 đã xác minh. Nhập mã tại lời nhắc ẩn, không đưa vào dòng lệnh hoặc log. Giữ các nhãn mặc định. Không dùng `--replace`.

```bash
./config.sh --url https://github.com/duytran2525/nt548-8d-copilot --name eightd-academy-tv2 --labels nt548-8d-tv2 --work _work
```

Sau khi cấu hình thành công, quản trị viên cài dịch vụ bằng `sudo ./svc.sh install eightd-ci` và `sudo ./svc.sh start` tại thư mục runner. Đối chiếu tên, tài khoản tiến trình, trạng thái lắng nghe và trạng thái **Idle** trên GitHub. Nếu đã có cấu hình hoặc service, kiểm tra hiện trạng trước khi làm tiếp.

Bước đầu của job kiểm tra tên runner, hệ điều hành, kiến trúc, tài khoản, dấu xác thực máy do root quản lý, dịch vụ K3s và Git nội bộ, nhánh `gitops-demo` và helper. Nếu sai, job dừng trước checkout. Khi đổi máy, xác minh lại máy đích với người quản lý state trước khi tạo dấu xác thực mới. Không sao chép dấu xác thực giữa hai máy.

## Đối chiếu bản phát hành mới

Tại [PR tích hợp](https://github.com/duytran2525/nt548-8d-copilot/pull/1), GitHub Actions kiểm thử Compose, PostgreSQL, mô hình và quy tắc Prometheus trên runner tạm. Chỉ một lần chạy Academy đã triển khai và xác minh mới là bằng chứng trên EC2.

1. Trước khi chạy, kiểm tra nhánh đích và nhãn runner `nt548-8d-tv2`. Nếu có `NT548_GITOPS_REPOSITORY`, ghi nhận cả SHA nguồn manifest ở nhánh `gitops-demo` của repo đó.
2. Trong `nt548-app-evidence`, đối chiếu `evidence/model-metrics.json` lấy từ image với mã API trong các tệp `smoke*.json` của ca đạt. Tệp `smoke-mismatch.json` là ca âm phải bị từ chối. `nt548-model-baseline` chỉ chứa kết quả đối chứng.
3. Trong lượt Academy, `nt548-verified-images` mang theo `image-ids.json` và `model-metrics.json`. Job publish kiểm tra cả ba ID, đối chiếu metrics rồi tải lên GHCR. Job deploy nhận thêm `nt548-registry-digests.txt` và truyền `EIGHTD_RELEASE_ARTIFACT_DIR` cho `set-release.mjs`. Kết quả là `ops/k8s/release.json` ở repo GitOps nội bộ.
4. Lệnh verify trên node nhận revision, ID báo cáo, SHA-256 và mã mô hình. Luồng này đã qua năm kịch bản A–E ngày 22/12/2026 ở bản `13a867d`, xem [bộ minh chứng](submission/evidence/tv2-academy-20261222T145109Z/README.md).

## Khi lượt phát hành dừng giữa chừng

Job bị hủy, quá giờ hoặc mất runner có thể để cổng tiếp nhận ở trạng thái đóng. Khi đó ứng dụng vẫn cho đọc báo cáo, còn yêu cầu phân tích mới nhận HTTP 503. Đây là trạng thái an toàn. Không bấm **Cancel** khi job `deploy` đang chạy. Để mở lại, vào node qua Session Manager:

```bash
sudo /usr/local/lib/eightd/academy-node gate status
sudo git -C /srv/eightd/gitops log -3 --oneline
sudo k3s kubectl -n argocd get application eightd
sudo k3s kubectl -n eightd-demo get pods
```

1. Ghi lại `ownerRun`. Kiểm tra trên GitHub rằng lượt đó đã kết thúc.
2. Kiểm tra Argo CD báo `Synced / Healthy` ở đúng HEAD và mọi Pod đều sẵn sàng. Nếu HEAD là bản lỗi, hoàn tác commit đó trước khi mở cổng.
3. Đọc lại báo cáo mẫu bằng lệnh `verify` của `academy-node.sh`, dùng ID, SHA-256 và mã mô hình của revision đang chạy.
4. Mở cổng bằng đúng chủ cũ: `sudo /usr/local/lib/eightd/academy-node gate open <ownerRun>`.

Nếu Pod chết khi đang phân tích, báo cáo có thể kẹt ở `Analyzing` và lượt phát hành sau sẽ đợi đến hết hạn. Sau khi xác nhận Pod cũ đã mất, chuyển đúng báo cáo đó sang `Failed` rồi mở cổng:

```bash
sudo /usr/local/lib/eightd/academy-node gate close recover-1
sudo /usr/local/lib/eightd/academy-node gate fail recover-1 <report-id>
sudo /usr/local/lib/eightd/academy-node gate open recover-1
```

Các lệnh đi qua `academy-node`, lệnh duy nhất mà quy tắc sudoers cho phép tài khoản `eightd-ci` chạy. Lệnh `fail` chỉ nhận một ID, đòi cổng do đúng chủ giữ và từ chối báo cáo vừa thay đổi trong 10 phút gần nhất. Hàng của cổng bị khóa trong lúc cập nhật báo cáo, nên lệnh `open` không thể chen vào giữa. Node dựng trước ngày 25/12/2026 cần chạy lại playbook để có lệnh này.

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

Node dùng Ubuntu 24.04. Với địa chỉ SSH có thể truy cập trực tiếp, chạy `ansible-playbook -i <inventory> -e academy_gitops=true ops/ansible/k3s.yml`. Khi quản trị qua Systems Manager, chuyển `ops/ansible` cùng `ops/scripts/cloud-smoke.py`, `ops/scripts/academy-gate.sh` và `ops/scripts/academy-node.sh` vào máy, cài `ansible-core` và chạy playbook qua inventory `localhost,` với `-c local`. Sau đó làm theo mục [Runner riêng của TV2](#runner-riêng-của-tv2).

## Kiểm soát chi phí

Cấu hình demo dùng một node, tín dụng CPU Standard, một IPv4 gắn với máy và một ổ gp3. Sau buổi demo, chọn **End Lab** hoặc dừng EC2 để ngắt thời gian tính phí máy. Ổ lưu trữ tiếp tục dùng tín dụng trong lúc giữ dữ liệu. Khi khóa học hoặc nhu cầu dùng demo đã kết thúc, đối chiếu state để dọn tài nguyên của riêng đồ án.

- [Kiểm tra giá EC2](https://aws.amazon.com/ec2/instance-types/t3/)
- [Chi phí EBS](https://aws.amazon.com/ebs/pricing/)
- [Chi phí IPv4](https://aws.amazon.com/vpc/pricing/)
- [Kết nối bằng Session Manager](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-sessions-start.html)
