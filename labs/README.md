# Thực hành NT548.R12

Lab 1 và Lab 2 dùng mã hạ tầng riêng. Lab 2 sử dụng ứng dụng microservices 8D Copilot đã có trong repo để build, test và triển khai. Phần Terraform của lab có state riêng trong `labs/.local`. Mỗi lần kiểm thử AWS chỉ cần một kiến trúc VPC của lab hoạt động.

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

Workflow **NT548 Lab 2 Terraform on AWS** chỉ áp dụng hạ tầng khi dispatch rõ thao tác `apply` hoặc `destroy`. Đặt biến repo `ENABLE_NT548_LAB_AWS=true` khi tài khoản đã phê duyệt lab, và đăng ký runner Linux x64 có nhãn `nt548-labs`, AWS CLI, jq và Python 3. Runner vận hành với một IAM role AWS được cấp quyền tương ứng. Lưu file biến JSON từ Lab 1 vào `$HOME/.local/state/nt548-labs/terraform.tfvars.json` của tài khoản runner. File cấu hình và state cần giữ trên cùng máy runner cho vòng apply/destroy. Checkov chạy trên GitHub-hosted runner trước job AWS. Sau khi triển khai, job chạy lại bộ kiểm thử Lab 1 và lưu artifact kết quả.

### Lab 2.2 · CodeCommit → CodeBuild → CodePipeline → CloudFormation

CodeBuild chạy `cfn-lint`, đóng gói nested templates và chạy Taskcat với một stack tạm theo một region. Sau khi stack kiểm thử được dọn, CodePipeline dùng artifact đã kiểm để triển khai stack `nt548-lab-cfn-pipeline`.

Cần repo CodeCommit cho riêng lab, một S3 bucket artifact private và ba role có trust tương ứng với CodePipeline, CodeBuild và CloudFormation. Role pipeline cần đọc CodeCommit và S3, chạy CodeBuild, gọi CloudFormation và pass role deploy. Role build cần ghi log/S3, tạo và dọn stack Taskcat, cung cấp các quyền tài nguyên của stack. Role deploy cần quyền cho mọi thành phần của stack và pass role Lambda, EC2 theo cấu hình. Dùng role có sẵn và báo lại quyền bị từ chối trước khi triển khai. Tạo repo nguồn nếu cần, rồi chạy:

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

Profile `nt548` hết hạn khi kiểm tra AWS. Phần apply và kiểm tra NAT, SSH trên AWS của Lab 1, cùng hai pipeline hạ tầng của Lab 2, đang chờ phiên Learner Lab mới. [Báo cáo Lab 1](reports/NT548-Lab-01-Bao-cao.docx) · [Báo cáo Lab 2](reports/NT548-Lab-02-Bao-cao.docx)

## Tài liệu tra cứu

- [CloudFormation nested stacks](https://docs.aws.amazon.com/AWSCloudFormation/latest/UserGuide/using-cfn-nested-stacks.html)
- [CodeBuild với CodePipeline](https://docs.aws.amazon.com/codebuild/latest/userguide/how-to-create-pipeline.html)
- [Taskcat](https://aws-ia.github.io/taskcat/)
- [Giá NAT Gateway và IPv4](https://aws.amazon.com/vpc/pricing/)
