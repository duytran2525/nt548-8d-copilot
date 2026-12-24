# Thực hành NT548.R12

> **Bài nộp chính thức nằm ở ba repo riêng:** [Lab 01](https://github.com/duytran2525/nt548-lab01-aws-iac), [Lab 02](https://github.com/duytran2525/nt548-lab02-cicd), [Lab 03](https://github.com/duytran2525/nt548-lab03-monitoring). Thư mục này giữ lịch sử phát triển đến ngày 14/12/2026. Riêng câu 2 của Lab 02 đã chạy đúng CodeCommit, CodeBuild và CodePipeline ngày 24/12/2026, xem [minh chứng](https://github.com/duytran2525/nt548-lab02-cicd/tree/main/labs/02/evidence/native). Các báo cáo DOCX trong `reports/` là bản nháp cũ.

Lab 1 và Lab 2 dùng mã hạ tầng riêng. Lab 2 sử dụng ứng dụng microservices 8D Copilot đã có trong repo để build, test và triển khai. Phần Terraform của lab có state riêng trong `labs/.local` khi chạy trên máy cá nhân. Trên Academy, mỗi lượt kiểm thử có state riêng trong thư mục của runner. Mỗi lần kiểm thử AWS chỉ cần một kiến trúc VPC của lab hoạt động.

## Chạy kiểm thử trên AWS Academy

Chỉ dùng tài khoản lab được cấp. Vào Learner Lab, kiểm tra credit rồi chọn Start Lab. Đợi runner `eightd-academy` có nhãn `nt548-academy` về trạng thái Online. Runner Linux x64 dùng instance profile gắn với `LabRole` tại `us-east-1`. Máy cần có Python 3.12, OpenSSH, curl và jq. Các công cụ còn thiếu như AWS CLI, Terraform và thư viện Python được tải vào thư mục tạm của job. Các lệnh dưới đây dùng GitHub CLI đã đăng nhập và chạy từ PowerShell.

```powershell
$repo = 'duytran2525/nt548-8d-copilot'
$branch = 'nt548/8d-devops'
gh variable set ENABLE_NT548_LAB_AWS -R $repo --body true
gh workflow run nt548-lab-academy.yml -R $repo --ref $branch -f operation=preflight
```

1. Đọc kết quả từng lệnh trong bước **Verify Academy permissions and capacity**. Kiểm tra `LabInstanceProfile`, EC2, NAT, EIP, Systems Manager, S3, Lambda và CloudFormation. Kiểm tra riêng CodeCommit, CodeBuild, CodePipeline cùng các role tương ứng. Quyền liệt kê dịch vụ chưa chứng minh được quyền triển khai.
2. Chạy `gh workflow run nt548-lab-terraform.yml -R $repo --ref $branch -f operation=academy-test`. Sau Checkov, Terraform lập kế hoạch, tạo mạng, kiểm tra và hủy tài nguyên theo đúng state của lượt chạy. Tải `nt548-lab-terraform-evidence` để xem kết quả. Nếu việc dọn gặp lỗi, giữ state ở `~/.local/state/nt548-labs/test-<run-id>-<attempt>` để khôi phục.
3. Sau khi Terraform dọn xong, chọn cách chạy CloudFormation. Dùng `cloudformation-test` nếu chỉ cần kiểm thử Lab 1. Dùng `cloudformation-pipeline` cho phương án GitHub Actions của Lab 2, câu 2. Cách thứ hai kiểm tra mẫu trên stack Taskcat rồi triển khai lại gói đã đạt lên một stack mới. Chỉ cần chạy một trong hai chế độ cho mỗi lần demo.
4. Đối chiếu các dòng `PASS`, trạng thái xóa stack, NAT, EIP, EC2 và bucket tạm. Chạy lại `preflight` để so số tài nguyên với ban đầu. Tắt quyền chạy bằng `gh variable delete ENABLE_NT548_LAB_AWS -R $repo` nếu biến này được tạo cho buổi thực hành, rồi chọn End Lab khi các tác vụ đã kết thúc.

Mỗi lượt tạo một máy khách t3.micro tạm trong subnet public của runner, ngoài VPC cần kiểm thử. Máy khách không nhận lưu lượng vào. Đích SSH duy nhất được phép là IPv4 /32 của EC2 public trong bài. Chiều ngược lại, EC2 public chỉ cho phép địa chỉ /32 của máy khách. Systems Manager cung cấp khóa công khai để xác minh máy chủ. Khóa bí mật nằm trong bộ nhớ tạm của máy khách. Kết nối SSH đến máy private đi qua máy public bằng ProxyJump. Cuối lượt, stack máy khách và nhóm bảo mật riêng được xóa. Mỗi lượt chỉ tạo một mạng để hạn chế thời gian tính phí NAT. Tránh hủy workflow khi đang tạo hoặc dọn tài nguyên.

## Lab 1 · Terraform và CloudFormation

Hai bản hạ tầng dùng cùng sơ đồ và bộ kiểm thử.

- Module mạng tạo VPC `10.54.0.0/16`, subnet public `10.54.1.0/24`, subnet private `10.54.2.0/24`, IGW, NAT Gateway, Elastic IP và route tables.
- Module bảo mật giới hạn SSH vào máy public theo một IPv4 `/32`. Máy private chỉ nhận SSH từ security group của máy public. VPC default group bỏ toàn bộ luật. CloudFormation dùng Lambda custom resource để cập nhật chính default group do VPC tạo.
- Module máy chạy hai EC2 Amazon Linux 2023, cùng AZ, IMDSv2 và gp3 mã hóa. Chỉ EC2 public có địa chỉ IPv4 public.

Cần AWS CLI, Terraform 1.12.x, Python 3.12 và profile AWS còn hiệu lực. Chạy lệnh dưới đây từ thư mục gốc repo bằng PowerShell 7. Tạo khóa SSH riêng cho hai lab và giữ khóa bí mật ở máy. Thay CIDR tài liệu và đường dẫn khóa public bằng thông tin thực tế. Kiểm tra tín dụng, quota NAT Gateway, quyền EC2, Systems Manager và CloudFormation trước khi tạo. Role Lambda phải có trust cho `lambda.amazonaws.com` cùng quyền đọc và thu hồi rule của security group. Chạy lần lượt các phương án để giảm thời gian tính phí NAT.

```powershell
$env:AWS_PROFILE = 'nt548'
$env:AWS_DEFAULT_REGION = 'us-east-1'
$cidr = '203.0.113.20/32'
$publicKey = (Get-Content "$HOME/.ssh/nt548-labs.pub" -Raw).Trim()
aws sts get-caller-identity
New-Item -Type Directory -Force labs/.local | Out-Null
$lab = (Resolve-Path labs/.local).Path
@{
  operator_cidr = $cidr
  operator_public_key = $publicKey
  instance_profile_name = 'LabInstanceProfile'
} | ConvertTo-Json | Set-Content "$lab/terraform.tfvars.json" -Encoding utf8NoBOM
```

### Lab 1.1 · Terraform

```powershell
terraform -chdir=labs/01/terraform init
terraform -chdir=labs/01/terraform fmt -check -recursive
terraform -chdir=labs/01/terraform validate
terraform -chdir=labs/01/terraform test
terraform -chdir=labs/01/terraform plan "-var-file=$lab/terraform.tfvars.json" "-state=$lab/terraform.tfstate" "-out=$lab/terraform.tfplan"
terraform -chdir=labs/01/terraform apply "-state=$lab/terraform.tfstate" "$lab/terraform.tfplan"
terraform -chdir=labs/01/terraform output -json "-state=$lab/terraform.tfstate" |
  Set-Content "$lab/terraform-outputs.json" -Encoding utf8NoBOM
python labs/01/scripts/verify.py --terraform-outputs "$lab/terraform-outputs.json" --operator-cidr "$cidr"
```

Trước khi chạy bộ kiểm thử, đợi hai EC2 báo Running và Online trong Systems Manager. Bộ test kiểm tra VPC, subnet, IGW, NAT, route table, luật security group, EC2, SSH từ public tới private và địa chỉ outbound của máy private. Sau khi thu kết quả, xem `terraform plan -destroy` với đúng state và var-file rồi áp dụng plan đó để giải phóng NAT và Elastic IP.

### Lab 1.2 · CloudFormation

Dùng một S3 bucket private đã tạo, cùng region và có quyền package, ghi và đọc template con. Tên bucket dưới đây là biến đầu vào.

```powershell
$bucket = '<private-lab-bucket>'
aws cloudformation package --template-file labs/01/cloudformation/template.yml --s3-bucket "$bucket" `
  --s3-prefix nt548/nested --output-template-file "$lab/packaged.yml"
aws cloudformation deploy --stack-name nt548-lab-cfn --template-file "$lab/packaged.yml" `
  --capabilities CAPABILITY_AUTO_EXPAND --parameter-overrides "OperatorCidr=$cidr" "OperatorPublicKey=$publicKey"
python labs/01/scripts/verify.py --stack nt548-lab-cfn --operator-cidr "$cidr"
```

Xem trạng thái các stack con trong CloudFormation. Sau khi ghi nhận kết quả, xóa stack `nt548-lab-cfn` và đợi `stack-delete-complete` để kiểm tra NAT đã được dọn. Có thể giữ bucket artifact riêng nếu dùng tiếp ở Lab 2.

## Lab 2 · Tự động hóa và triển khai microservices

### Lab 2.1 · Terraform với GitHub Actions và Checkov

Ngoài chế độ `academy-test` tự dọn, workflow **NT548 Lab 2 Terraform on AWS** hỗ trợ chạy riêng hai thao tác `apply` và `destroy` trên runner cố định. Đặt biến repo `ENABLE_NT548_LAB_AWS=true` khi tài khoản đã phê duyệt lab, và đăng ký runner Linux x64 có nhãn `nt548-labs`, AWS CLI, jq và Python 3. Runner vận hành với một IAM role AWS được cấp quyền tương ứng. Lưu file biến JSON từ Lab 1 vào `$HOME/.local/state/nt548-labs/terraform.tfvars.json` của tài khoản runner. File cấu hình và state cần giữ trên cùng máy runner cho vòng apply/destroy. Checkov chạy trên GitHub-hosted runner trước job AWS. Sau khi triển khai, job chạy lại bộ kiểm thử Lab 1 và lưu artifact kết quả.

### Lab 2.2 · Triển khai CloudFormation từ CodeCommit

#### Phương án đang dùng trên AWS Academy

GitHub Actions điều phối các bước thay cho CodePipeline. Runner `eightd-academy` thực hiện phần build và test thay cho CodeBuild. Mã nguồn vẫn được đọc từ CodeCommit theo một SHA cố định. CloudFormation tạo hạ tầng thật ở `us-east-1`. Repo nguồn tạm chỉ nhận sáu tệp liên quan đến CloudFormation. Quy trình bắt đầu khi chọn **Run workflow** trên nhánh đồ án. Việc đẩy mã lên GitHub không tự tạo tài nguyên trong Learner Lab.

```mermaid
flowchart TD
    A[GitHub Actions / Run workflow] --> B[CodeCommit / đọc 6 tệp theo SHA]
    B --> C[cfn-lint và đóng gói CloudFormation lên S3]
    C --> D[Taskcat / tạo stack thử]
    D -->|CREATE_COMPLETE| E[Xóa stack thử và đối chiếu SHA-256]
    E -->|Gói khớp| F[CloudFormation / tạo stack triển khai]
    F --> G[10 kiểm tra về mạng, EC2 và SSH]
    G --> H[Thu hồi tài nguyên và lưu kết quả]
    D -->|Lỗi| I[Dừng triển khai và dọn tài nguyên]
    E -->|Gói thay đổi| I
```

Sau bước kiểm tra quyền đầu buổi, dùng **Actions → NT548 Lab AWS Academy → Run workflow → cloudformation-pipeline** hoặc chạy lệnh sau.

```powershell
$repo = 'duytran2525/nt548-8d-copilot'
$branch = 'nt548/8d-devops'
gh workflow run nt548-lab-academy.yml -R $repo --ref $branch -f operation=cloudformation-pipeline
```

| Giai đoạn | Điều kiện để đi tiếp |
| --- | --- |
| Source | Runner đối chiếu từng byte của sáu tệp lấy từ cùng một commit CodeCommit với mã trên nhánh đồ án. |
| Build | `cfn-lint` kiểm tra mẫu chính và ba mẫu con. AWS CLI đóng gói một lần. Runner tính SHA-256 từ danh sách mã băm của mẫu đã đóng gói, tệp tham số và ba đối tượng mẫu con trên S3. |
| Test | Taskcat tạo stack thử. Runner chờ `CREATE_COMPLETE`, xóa stack này và đợi xóa xong trước khi tiếp tục. |
| Deploy | Runner đọc lại ba đối tượng trên S3 và tính lại mã băm của gói. Nếu khớp, CloudFormation tạo stack đích riêng từ đúng gói đã kiểm tra. |
| Verify | Kiểm tra VPC, subnet, IGW, NAT, route, luật bảo mật, EC2, hai đường ra HTTPS và SSH hai chặng. |
| Cleanup | Chờ xóa stack đích và ba stack con, dọn S3 cùng máy khách kiểm thử, lưu kết quả trong `nt548-cloudformation-evidence`. |

**Kiểm tra không cần bật AWS.** Mở phần Summary của lượt chạy, tải artifact `nt548-cloudformation-evidence` và giải nén. Có thể dùng bản đã lưu trong repo như lệnh dưới đây hoặc thay đối số cuối bằng đường dẫn tới bản vừa tải. Dùng Python 3 để kiểm tra thứ tự các bước, SHA-256, tên hai stack, mười phép kiểm và các dòng xác nhận dọn tài nguyên. Lệnh thứ hai chạy bốn ca lỗi độc lập bằng Bash với AWS và Taskcat giả lập.

```bash
python labs/02/scripts/verify-pipeline.py labs/02/evidence/nt548-cfn-evidence.txt
bash labs/02/tests/pipeline-gates.sh
```

Nếu Taskcat lỗi hoặc một trong ba thành phần của gói thay đổi (mẫu chính, tham số, mẫu con), bài kiểm thử phải xác nhận không có lệnh tạo stack đích và quy trình đã gọi bước dọn. File kết quả giúp đối chiếu các bước. Dùng liên kết GitHub Actions để xác nhận nguồn gốc của lượt chạy.

#### Mẫu CodeBuild và CodePipeline theo đề bài

Mẫu này vẫn được giữ để chạy khi có môi trường cấp đủ quyền. Nó chưa được chạy trọn quy trình trên tài khoản Academy hiện tại.

CodeBuild chạy `cfn-lint`, đóng gói nested templates và chạy Taskcat với một stack tạm theo một region. Sau khi stack kiểm thử được dọn, CodePipeline dùng artifact đã kiểm để triển khai stack `nt548-lab-cfn-pipeline`.

Dùng nhánh `nt548/8d-devops` trong CodeCommit. Cần repo CodeCommit cho riêng lab, một S3 bucket artifact private và ba role có trust tương ứng với CodePipeline, CodeBuild và CloudFormation. Role pipeline cần đọc CodeCommit và S3, chạy CodeBuild, gọi CloudFormation và pass role deploy. Role build cần ghi log/S3, tạo và dọn stack Taskcat, cung cấp các quyền tài nguyên của stack. Role deploy cần quyền cho mọi thành phần của stack và pass role Lambda, EC2 theo cấu hình. Dùng role có sẵn và báo lại quyền bị từ chối trước khi triển khai. Tạo repo nguồn nếu cần, rồi chạy:

```powershell
aws codecommit create-repository --repository-name nt548-lab-cloudformation
python labs/02/codepipeline/publish-source.py --repo nt548-lab-cloudformation
aws cloudformation deploy --stack-name nt548-lab-pipeline --template-file labs/02/codepipeline/pipeline.yml `
  --parameter-overrides "ArtifactBucket=$bucket" "OperatorCidr=$cidr" "OperatorPublicKey=$publicKey" `
  "PipelineRoleArn=$pipelineRole" "BuildRoleArn=$buildRole" "DeployRoleArn=$deployRole"
python labs/01/scripts/verify.py --stack nt548-lab-cfn-pipeline --operator-cidr "$cidr"
```

Vào CodePipeline để đối chiếu revision CodeCommit và trạng thái cả ba stage. Lấy báo cáo từ `taskcat_outputs` trong artifact build. Khi đã nghiệm thu, dừng cập nhật nguồn của pipeline và dọn stack triển khai, stack pipeline và artifact dùng riêng theo phạm vi cho phép.

### Lab 2.3 · Build, test, SonarQube và Kubernetes

Đề cho phép dùng dịch vụ CI/CD tương đương Jenkins. Workflow **NT548 lab validation** dùng GitHub Actions. Bấm **Run workflow** trên nhánh đồ án. Quy trình dựng và test 8D Copilot trên Docker, chạy SonarQube Community Build cô lập trên runner và triển khai ba image đã kiểm vào cụm K3s tạm. Job triển khai chờ kết quả SonarQube và cổng CI. Ở cuối log, đối chiếu trạng thái deployment Argo CD, pod, PostgreSQL PVC và smoke test nghiệp vụ. Lấy artifact `nt548-lab-sonarqube` để xem quality gate và số liệu mã nguồn. SonarQube và cụm demo được dọn khi lượt CI kết thúc.

## Lab 3 · Giám sát microservices trên Kubernetes

[Hướng dẫn Lab 3](03/README.md) trình bày cách chạy ứng dụng mẫu 8D trên kind, cài Cilium, cert-manager và kube-prometheus-stack, kiểm tra HTTPS, ServiceMonitor, ba luật cảnh báo và hai dashboard Grafana. Workflow chạy độc lập với AWS. Đã kiểm tra cả chế độ nội bộ và [lượt gửi thật](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/49233870129). Slack và Gmail đều nhận được hai thông báo khi xảy ra lỗi và khi dịch vụ phục hồi.

[Báo cáo Lab 3](reports/NT548-Lab-03-Bao-cao.docx) · [Mã nguồn](03) · [Minh chứng](03/evidence)

## Kết quả Lab 1 và Lab 2

Terraform validate và hai ca kiểm thử mô phỏng đạt. `cfn-lint` đạt cho bốn template Lab 1 và template pipeline. Checkov đạt 8 phép kiểm, 0 lỗi.

Job Docker ghi 1.446 bài Jest đạt và 22 bài Microsoft Graph được bỏ qua. SonarQube báo quality gate `OK`. Job Kubernetes đồng bộ Argo CD đến revision `4be257d`, PostgreSQL PVC `Bound` và smoke test báo cáo cùng mô hình đạt. Cụm tạm được dọn sau khi kiểm tra. [Lượt kiểm tra GitHub Actions](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/46592394999)

### Kiểm thử AWS Academy ngày 14/12/2026

| Bài | Bằng chứng | Kết quả |
| --- | --- | --- |
| 1 và 2.1 | [Terraform trên GitHub Actions](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/49240801353) · [Trích log](02/evidence/terraform.json) | Checkov đạt 8/8. Terraform tạo 23 tài nguyên, đạt 10/10 phép kiểm mạng và hủy đủ 23. |
| 1, bản CloudFormation | [CodeCommit và Taskcat](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/49241362669) · [Trích log](02/evidence/cloudformation.json) | Đối chiếu sáu tệp tại revision `263bb021e6a89ad1001f8567c5b38014a7ee827d` của repo CodeCommit tạm. cfn-lint kiểm tra bốn mẫu. Taskcat tạo stack thành công và cả 10 phép kiểm đều đạt. |
| 2.2, phương án thay thế | [GitHub Actions trên AWS Academy](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/49256605586) · [Tệp kết quả](02/evidence/nt548-cfn-evidence.txt) · [Nhật ký có mốc thời gian](02/evidence/pipeline.json) | CodeCommit `e848b7e0f4`. Taskcat và stack triển khai riêng đều đạt `CREATE_COMPLETE`. Gói có cùng SHA-256 trước và sau kiểm thử. Mạng đích đạt 10/10. |
| 2.3 | [Docker, SonarQube và K3s](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/46592394999) | GitHub Actions thực hiện CI/CD thay cho Jenkins theo lựa chọn của đề. |

Các lượt kiểm thử trên AWS xác nhận cùng kết quả về VPC, subnet, IGW và NAT, hai tuyến mặc định, nhóm bảo mật, IP, IMDSv2, cổng SSH nội bộ, hai đường HTTPS và hai lần đăng nhập SSH. Địa chỉ Internet của máy private trùng với Elastic IP của NAT. Máy khách nằm ở VPC khác. Đăng nhập vào máy private đi qua máy public. Các trường `createdAt` và `updatedAt` trong trích log dùng giờ UTC và bao gồm thời gian chờ runner.

**Phạm vi của câu 2.** Phương án thay thế đã chạy đầy đủ từ CodeCommit đến stack đích. Do đề bài yêu cầu đích danh CodeBuild và CodePipeline, việc dùng GitHub Actions thay hai dịch vụ này cần giảng viên chấp thuận. Trong [lần kiểm tra quyền](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/49256327036), CodeBuild trả `AccessDeniedException` cho `ListProjects`. CodePipeline cho phép `ListPipelines` nhưng chưa có IAM role cho hai dịch vụ. Nếu cần chạy đúng hai dịch vụ này, dùng môi trường đã cấp đủ quyền và các role phù hợp để chạy [mẫu pipeline](02/codepipeline/pipeline.yml) qua đủ Source, BuildAndTest và Deploy. Sau đó đối chiếu SHA nguồn, artifact kiểm thử, stack đích và chạy lại `verify.py`.

[Kiểm kê sau khi chạy phương án thay thế](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/49256854488) · [Kiểm kê sau Lab 1](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/49243316978) · [Trích log](02/evidence/preflight.json). Không còn EC2 hay VPC của hai bài, NAT Gateway, Elastic IP, stack thử, bucket và repo nguồn tạm. Tại thời điểm kiểm tra, tài khoản còn một EC2 của đồ án 8D và hai VPC như trước khi chạy bài.

[Báo cáo Lab 1](reports/NT548-Lab-01-Bao-cao.docx) · [Báo cáo Lab 2](reports/NT548-Lab-02-Bao-cao.docx)

## Tài liệu tra cứu

- [CloudFormation nested stacks](https://docs.aws.amazon.com/AWSCloudFormation/latest/UserGuide/using-cfn-nested-stacks.html)
- [CodeBuild với CodePipeline](https://docs.aws.amazon.com/codebuild/latest/userguide/how-to-create-pipeline.html)
- [Taskcat](https://aws-ia.github.io/taskcat/)
- [Giá NAT Gateway và IPv4](https://aws.amazon.com/vpc/pricing/)
