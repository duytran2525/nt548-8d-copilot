# Bàn giao TV2 · Nghiệm thu 8D Copilot trên AWS Academy EC2

**NT548.R12 · Nhóm 4 · 20/12/2026**
Mục tiêu là chứng minh bản phát hành mới trên EC2 giữ được báo cáo 8D và mô hình sau cập nhật, phát hiện đúng lỗi nghiệp vụ và tự hoàn tác. Đo riêng thời gian người dùng gặp lỗi. Chỉ thao tác trên môi trường demo của nhóm.

## Mốc tiếp nhận

- [PR #2](https://github.com/duytran2525/nt548-8d-copilot/pull/2) tại `caebf9b5c6805f4fae3a7eff943f66c1dd5b833a` đã chứa `e197154` của PR #1. [CI 50610422588](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/50610422588) đạt cả ba job. Kiểm tra lại HEAD và trạng thái PR trước khi tiếp tục.
- [Compose](submission/evidence/tv2-r1-r2-m-compose/drain-summary.json) và [k3d](submission/evidence/tv2-k3s-local-r3-o2/gitops-evidence.json) đã có kiểm thử, ba lần thay Pod và diễn tập HTTP 503. [Đo tải 3 + 3](submission/evidence/tv2-k1-k2-win11-compose/compare-result.json) dùng Compose. Không cần chạy lại các phép đo đã có chỉ để điền báo cáo.
- [B1/B2 ngày 20/12](submission/evidence/tv2-b1b2-s3-20261220T095303Z/run.json) đã đi qua S3 thật. Nguồn PostgreSQL 16 trên k3d, đích PostgreSQL 16 trong Docker tách biệt, khôi phục 41 giây. Giữ `appSha=7c9780a92bff60e6b22a8db47d209989744e23fb` cùng thay đổi chưa commit lúc thử. Bản sửa Windows và minh chứng được ghi ở `caebf9b`. Không sửa lịch sử, không suy ra RPO định kỳ.
- [AWS ngày 01/12](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/46622539923) đạt 49 giây từ lúc bắt đầu revert trên bản cũ. **EC2 của phiên bản mới chưa nghiệm thu.**

## 1. Bảo vệ worktree và kiểm tra phiên

Chỉ làm trong `E:\nt548-8d-copilot\ops\.local\worktrees\tv2`. Checkout cha có thay đổi chưa commit của nhiều repo. Không reset, clean, stash hoặc sửa checkout cha. Đọc tài liệu bàn giao từ nhánh `docs/nt548-acceptance-tv2` trên GitHub mà không cần đổi nhánh mã.

```powershell
$root = 'E:\nt548-8d-copilot\ops\.local\worktrees\tv2'
Set-Location -LiteralPath $root -ErrorAction Stop
$top = git rev-parse --show-toplevel
if ($LASTEXITCODE -or ($top.Replace('/', '\')) -ne $root) { throw 'Wrong worktree' }
git status -sb
git branch --show-current
git rev-parse HEAD
git fetch origin feat/nt548-tv2-integration nt548/8d-devops
git rev-list --left-right --count HEAD...origin/feat/nt548-tv2-integration
gh pr view 2 --json state,headRefOid,baseRefName,mergeable
gh pr checks 2
```

Nếu phát sinh thay đổi hoặc HEAD khác, đối chiếu với người đang làm trước khi thay đổi nhánh. Không tự merge PR. Ghi nhận riêng SHA mã, SHA nguồn manifest và revision GitOps trên EC2.

- [ ] Kiểm tra **thời gian còn lại và ngân sách hiện tại** trong Learner Lab trước mọi thao tác ghi AWS. Không dùng lại ảnh ngân sách hoặc thời gian của phiên cũ. Khi không xác minh được, dừng phần ghi, vẫn kiểm tra và sửa mã ngoại tuyến.
- [ ] Dùng phiên ngắn hạn profile `nt548`, vùng `us-east-1`. Kiểm tra riêng danh tính đúng lab, EC2 có khớp state của nhóm và SSM có báo Online. Không đưa định danh tài khoản, IP, instance ID hoặc token vào log chia sẻ.
- [ ] Xác định đang dùng node có sẵn hay môi trường trống. Nếu cần tạo lại, kiểm tra state đúng nơi, `academy_lab=true`, vùng và `operator_cidr` của người vận hành. [File ví dụ](terraform/demo.tfvars.example) dùng vùng khác. Đọc plan và xác nhận phạm vi chi phí, tài nguyên thay đổi trước khi áp dụng. Không tạo lại khi chưa xác định xong state.
- [ ] Kiểm tra dịch vụ runner Linux x64 có nhãn `nt548-academy`, tài khoản `eightd-ci`, SSM và địa chỉ Git nội bộ của Argo CD. Tệp `ops/.local/kubeconfig.yaml` trỏ k3d local. Trên EC2 kiểm tra node và namespace bằng `/usr/local/bin/k3s kubectl` qua phiên SSM. Cả hai môi trường đều có thể dùng tên `eightd-demo`.
- [ ] Kiểm tra `ENABLE_NT548_ACADEMY`, `NT548_GITOPS_REPOSITORY` và nguồn `gitops-demo` khi có repo riêng. Đối chiếu đầy đủ manifest, bản vá lỗi, dashboard, rules, receiver và ConfigMap. Xác minh `ENABLE_NT548_RELEASE` vì [workflow OIDC riêng](../.github/workflows/nt548-release.yml) có thể chạy khi push nhánh đích. Không bật luồng OIDC để chạy Academy.

Kiểm tra phiên chỉ đọc trên máy TV2. Không in credential hoặc toàn bộ đầu ra STS.

```powershell
$env:AWS_PROFILE = 'nt548'
$env:AWS_REGION = 'us-east-1'
aws sts get-caller-identity --no-cli-pager --output json | Out-Null
if ($LASTEXITCODE) { throw 'Refresh the Academy session' }
aws ssm describe-instance-information --no-cli-pager --query 'InstanceInformationList[].PingStatus' --output table
```

## 2. Xử lý trước lần chạy thật

Các điểm dưới đây được rà soát trên mã `caebf9b`. Kiểm tra bản mới nhất trước khi sửa. Ghi riêng kết quả test mô phỏng và kết quả chạy trên EC2.

| Vấn đề | Hành động và điều kiện qua |
|---|---|
| Cụm mới hoặc phiên bản cũ thiếu gate | [Script phát hành](scripts/release-academy.sh) gọi `gate close` trước commit, nhưng [migration](runtime/backend.mjs) tạo bảng khi backend khởi động. Tách rõ khởi tạo lần đầu với nâng cấp thông thường. Trên cụm trống, đưa lên bản nền có DB, migration và metadata trước khi thử rollout. Khi cần bản nền chuyển tiếp, dùng chiến lược Recreate có kiểm soát trước khi chuyển sang RollingUpdate. Trên DB cũ, kiểm tra không còn việc đang chạy, có bản sao của **đúng DB này**, migration bổ sung [bảng gate](sql/nt548_release_gate.sql) và bản backend hiểu gate. Không coi một lỗi truy cập DB là dấu hiệu cụm trống. Cấm thử lỗi khi thiếu bản tốt. |
| Thiếu dữ liệu cho strict smoke | [Workflow Academy](../.github/workflows/nt548-academy.yml) chưa cấp `EIGHTD_SMOKE_REPORT_ID` và `EIGHTD_EXPECTED_REPORT_SHA256` cho bước deploy. [Hàm build_verify_args](scripts/release-academy.sh) có thể chỉ gửi revision. Tạo báo cáo tổng hợp trên **chính Academy**, chờ `Analyzed`, lưu UUID và hash D1–D8 từ bản tốt. Truyền cả hai qua bước deploy. Đọc `modelVersion` từ `ops/k8s/release.json` của từng revision. Thiếu ID, hash hoặc phiên bản khi cập nhật phải dừng. Chỉ dùng phép kiểm nhanh cho khởi tạo. Không lấy UUID từ CI Compose hay k3d. |
| Lỗi trước và sau commit | Thử lỗi ở bước đợi việc, đồng bộ file, tạo metadata và commit. Khi hết hạn trước commit, chỉ mở lại nếu đúng chủ khóa, HEAD còn nguyên và bản cũ đã xác nhận an toàn. Sau commit, nếu HEAD khác candidate hoặc chưa xác minh được rollback, giữ khóa và ghi lý do. Kiểm tra HTTP 503 phát sinh tại đúng API báo cáo trong khi health vẫn đạt. Một 503 từ endpoint khác không đủ. |
| Helper trên node | Theo [Ansible](ansible/academy.yml), chuyển cả `ops/ansible/` và ba file `ops/scripts/academy-node.sh`, `ops/scripts/academy-gate.sh`, `ops/scripts/cloud-smoke.py` đúng cấu trúc. Chạy playbook `k3s.yml` với `academy_gitops=true` trên đúng node, kiểm tra helper đã cập nhật. Không mở đường quản trị qua frontend. |
| Dọn container restore | [restore-test.sh](backup/restore-test.sh) ở mốc bàn giao đăng ký dọn theo tên trước khi `docker run` thành công. Nếu cần thử lại, sửa trước để chỉ dọn bằng ID container do chính lần chạy này tạo thành công. Thêm test trùng tên bảo đảm container có sẵn còn nguyên. Không phục hồi vào `eightd_demo`. Dùng thư mục tải trống và prefix S3, bỏ phần `/backup.dump`. |

Chạy bằng PowerShell 7 trên máy TV2. Các lệnh dưới chỉ kiểm tra mã hoặc render manifest, không thay đổi cụm. Bộ test release trên Windows dùng `D:\Git\bin\bash.exe`. Trên Linux, kiểm tra bằng môi trường có Git, Bash và Node.js.

```powershell
$bash = 'D:\Git\bin\bash.exe'
node --test ops/tests/release-flow.test.mjs ops/tests/report-check.test.mjs ops/tests/model-version.test.mjs ops/tests/set-release.test.mjs
if ($LASTEXITCODE) { throw 'Release tests failed' }
& $bash ops/tests/backup.test.sh
if ($LASTEXITCODE) { throw 'Backup tests failed' }
& $bash ops/tests/restore.test.sh
if ($LASTEXITCODE) { throw 'Restore tests failed' }
kubectl kustomize ops/k8s | Out-Null
if ($LASTEXITCODE) { throw 'Manifest render failed' }
git diff --check
```

Bổ sung test hồi quy cho khởi tạo cụm trống, nâng cấp từ bản chưa có gate, thiếu từng đầu vào strict, sai model sau rollback và lỗi trước commit. [Các test hiện có](tests/release-flow.test.mjs) giả lập helper. Xác nhận CI trên chính commit mới trước khi chuyển sang EC2.

## 3. Nghiệm thu theo từng lượt

[NT548 Academy deployment](../.github/workflows/nt548-academy.yml) chỉ vào job verify khi `workflow_dispatch` chạy từ `nt548/8d-devops` và `ENABLE_NT548_ACADEMY=true`. Phối hợp để mã và manifest đã được duyệt thực sự có mặt ở nhánh được phép chạy. Không dùng trạng thái `skipped` làm bằng chứng. Hai giá trị `simulate_fault` dưới đây chỉ chọn kịch bản, không tự bổ sung UUID/hash còn thiếu ở mốc bàn giao.

| Lượt | Điều kiện và thao tác | Dấu hiệu cần lưu |
|---|---|---|
| A · Bản nền | `simulate_fault=false` sau khi xử lý khởi tạo. Kiểm tra dung lượng, bản sao dữ liệu hiện hữu, node, DB, gate và phiên bản helper. Tạo báo cáo tổng hợp. | Argo CD khớp revision, `Synced / Healthy`, gate mở, smoke có `Analyzed`, D1–D8, UUID, SHA-256 và ba nhóm dự đoán đúng phiên bản. |
| B · Bản tốt mới | `simulate_fault=false` trên thay đổi được duyệt có thay Pod thật. Đo riêng ca có tác vụ đang chạy bằng độ trễ demo, bắt được `Analyzing` trước khi đóng. Theo dõi ID đó đến khi hoàn tất, lấy hash trước thay Pod và kiểm lại sau thay. | Chủ khóa, số việc, thời gian chờ, Pod cũ/mới, ba lượt có đủ mốc nếu chốt R-02. Yêu cầu mới khi khóa đóng bị chặn trước ghi, khi mở lại tạo được báo cáo mới. |
| C · Hết hạn | Môi trường demo tách biệt, rút ngắn thời hạn thử và giữ tác vụ lâu hơn thời hạn. Tắt độ trễ sau thử. | Bằng chứng timeout thật, HEAD không đổi, gate mở đúng chủ và yêu cầu sau đó được nhận. Tách khỏi test giả lập R-03. |
| D · Lỗi và phục hồi | `simulate_fault=true` chỉ khi đã xác nhận bản tốt. Đo liên tục từ một điểm ổn định, lưu UTC bắt đầu và kết thúc revert. | Health 200, đúng API 503, tự `git revert` về cấu hình tốt, revision hoàn tác khớp Argo, kiểm UUID/hash/model cũ trước khi mở gate. Đo từ lúc bắt đầu revert tới strict smoke đạt, mục tiêu dưới 90 giây. |
| E · Cảnh báo | Nếu cần, thử 503 riêng có kiểm soát để đo Alertmanager, không kéo dài sự cố của lượt D. | UTC mẫu probe lỗi đầu và mẫu tốt đầu, thời gian receiver nội bộ nhận firing/resolved, mục tiêu ≤30/60 giây. |

So sánh lượt B với D để chứng minh script giữ bản đạt và chỉ hoàn tác bản lỗi khi đủ điều kiện. [Kịch bản cục bộ](scripts/local-k3s.ps1#L303) luôn hoàn tác bản thử lỗi trước khi đối chiếu kết quả 503. Mốc 21,8 giây trên k3d xác nhận tốc độ phục hồi trong kịch bản này.

Nếu chỉ có thể hoàn thành một phần, ghi rõ lượt nào chưa chạy. Không ghép các mốc UTC khác lần thử. Với continuity, lưu JSON và JSONL từ cùng một lượt theo [hướng dẫn k6](perf/README.md). Báo độ phân giải lấy mẫu, mẫu lỗi, chuỗi lỗi dài nhất, khoảng gián đoạn và thời gian revert riêng.

### Khi runner bị ngắt

Đầu tiên kiểm tra trên EC2 dưới đúng tài khoản vận hành, không dùng context k3d của máy cá nhân.

```bash
node=/usr/local/lib/eightd/academy-node
gitops=/srv/eightd/gitops
git -C "$gitops" rev-parse HEAD
git -C "$gitops" status --short
sudo -n "$node" gate status
```

Đối chiếu ownerRun, trạng thái runner và revision phục vụ. Nếu đang có tiến trình chạy, có thay đổi chưa hiểu rõ, HEAD khác dự kiến hoặc không có bản an toàn, giữ khóa và điều tra trước khi tiếp tục. Khi đã xác nhận runner cũ dừng, đúng chủ, không còn tác vụ dở và có đủ dữ liệu bản tốt, chạy kiểm tra bên dưới với các biến đã đối chiếu. Lệnh mở khóa là thao tác khôi phục có chủ đích sau khi người vận hành xác nhận.

```bash
sudo -n "$node" verify "$verified_revision" "$report_id" "$report_sha256" "$expected_model_version"
```

Chỉ sau khi lệnh trên đạt, kiểm tra lại HEAD và chủ khóa chưa đổi rồi thực hiện `sudo -n "$node" gate open "$owner_run"`. Kiểm tra lại `gate status` và xác nhận tạo báo cáo mới thành công. Không ép mở khóa của lượt khác.

## 4. Giao lại kết quả cho nhóm

- Đối chiếu `image-ids.json` với `docker image inspect` sau khi nạp từng archive trong job `publish`. Lưu riêng digest đẩy lên GHCR và định danh image thực chạy trên node. Trong [CI 50610422588](submission/evidence/ci-50610422588/run.json), giá trị `Metadata.ImageID` của Trivy khác ID Docker ở cả ba dịch vụ. Chưa xác lập quan hệ giữa hai trường này. Không dùng chúng thay thế cho nhau.
- Lưu bản gốc trong `ops/.local/evidence/<run-id>/`. Chỉ commit file đã lọc vào `ops/submission/evidence/tv2-academy-<UTC>/` theo [mẫu run.json](submission/evidence/README.md). Mỗi lượt có URL Actions, thời gian UTC, kết quả, app SHA, SHA nguồn manifest, revision GitOps, ba image ID, digest registry, modelVersion, modelSha256, reportId và reportSha256. Phân biệt revision sau revert với revision gốc.
- Đính kèm smoke trước/sau, mốc gate, lý do thất bại, ảnh Argo CD, Grafana và API qua SSM. Che mọi thông tin tài khoản và địa chỉ máy. Không commit token, dump, log thô, private key, Terraform state hay nội dung báo cáo thực. Nếu vướng quyền hoặc hết phiên, ghi rõ bước cuối đã thực hiện và bước còn thiếu.
- Gửi lại cho nhóm SHA commit minh chứng, URL workflow, đường dẫn kết quả và giới hạn. Kiểm tra chi phí, đóng phiên và xử lý tài nguyên tạm đúng phạm vi được duyệt. Giữ bản sao S3 cần dùng khi bảo vệ.
