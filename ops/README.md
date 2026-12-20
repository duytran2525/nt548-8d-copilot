# NT548.R12 · 8D Copilot DevOps

**Đề tài** — Xây dựng quy trình CI/CD theo GitOps, tích hợp DevSecOps và MLOps cho ứng dụng 8D Copilot trên Kubernetes tại AWS.

Ứng dụng React/Vite, SAP CAP và dữ liệu mẫu có sẵn từ dự án 8D Copilot. Nhánh `nt548/8d-devops` bổ sung môi trường container, cấu hình hạ tầng, pipeline, giám sát, khôi phục phiên bản và mô hình gợi ý nhóm lỗi. PR #2 dùng dữ liệu demo trên CI, Compose và K3s cục bộ. Bài khôi phục dùng S3 thật. Nhóm chưa nghiệm thu bản mới trên EC2.

[Báo cáo HTML](submission/NT548-8D-Copilot-Bao-cao.html) · [Bản Word](submission/NT548-8D-Copilot-Bao-cao.docx) · [Slide HTML](submission/NT548-8D-Copilot-Slide.html)

[Biên bản](VERIFICATION.md) · [12 ca nghiệm thu](../docs/superpowers/plans/2026-12-19-nt548-8d-copilot.md#nghiem-thu) · [Minh chứng](submission/evidence/README.md) · [Đo k6](perf/README.md) · [Bàn giao AWS](TV2-AWS-HANDOFF.md)

## Kiến trúc

```mermaid
flowchart LR
    TF[Terraform tạo EC2] --> AN[Ansible cài K3s]
    AN --> CL[Kubernetes]
    SRC[Git và pull request] --> CI[GitHub Actions]
    CI --> BUILD[Jest, Docker, Checkov và Trivy]
    ML[Dữ liệu mẫu và F1-macro] --> REG[Image đã kiểm tra]
    BUILD --> REG
    REG --> GIT[Commit cấu hình GitOps]
    GIT --> ARGO[Argo CD]
    ARGO --> CL
    CL --> DATA[React, CAP, PostgreSQL và mô hình]
    DATA --> MON[Prometheus và Grafana]
    DATA --> TEST[Kiểm tra báo cáo và mô hình]
    TEST -->|Lỗi| REV[Hoàn tác commit]
    REV --> GIT
```

| Mục | Mã triển khai | Minh chứng |
|---|---|---|
| Cloud, IaC, quản lý cấu hình | `ops/terraform`, `ops/ansible/k3s.yml` | Terraform validate, Ansible syntax-check. Khi có AWS, đối chiếu plan và node Ready. |
| Git, container, CI, DevSecOps | `ops/docker`, `compose.nt548.yml`, `.github/workflows/nt548-ci.yml` | Jest, bản build sạch, smoke test và kết quả Checkov/Trivy. |
| CD, Kubernetes, GitOps | `ops/k8s`, `ops/scripts/kube-demo.mjs` | Git commit trùng revision Argo CD đồng bộ, report đọc được từ dữ liệu mẫu. |
| Giám sát và rollback | `ops/k8s/observability`, `ops/scripts/cloud-smoke.py`, `ops/scripts/release-academy.sh` (Academy), `ops/scripts/release.sh` (OIDC) | API có lỗi trong khi health vẫn OK, revert Git, API phục hồi, ghi nhận thời gian. |
| MLOps | `ops/ml`, `ops/docker/model.Dockerfile` | F1-macro trên tập test cố định. Bản dưới ngưỡng không sinh model. Thành phần 8D hiển thị gợi ý và mã phiên bản. |

## Chạy Compose trên máy local

Cần Node.js 22, Git, Docker Engine Linux và Docker Compose. Tại thư mục gốc của repo:

```powershell
node ops/scripts/setup-demo.mjs
docker compose --env-file .env.nt548.local -f compose.nt548.yml build backend frontend model
docker compose --env-file .env.nt548.local -f compose.nt548.yml up --no-build -d --wait --wait-timeout 240
```

Mở [8D Copilot local](http://127.0.0.1:8088). Trong chi tiết một báo cáo có mô tả, bấm **Suggest defect group** để kiểm tra kết quả và phiên bản mô hình. Cổng được bind vào loopback. Tài khoản demo có mật khẩu sinh ngẫu nhiên trong file môi trường local. Frontend proxy cấp quyền demo phía máy chủ.

### Đối chiếu chính xác sau khi khởi động lại

Trong PowerShell 7 trên Windows, lấy phiên bản kỳ vọng từ image vừa dựng. Khi nghiệm thu một lần triển khai, thay giá trị này bằng `modelVersion` trong `release.json` của revision tương ứng. Không lấy phiên bản kỳ vọng từ API đang được kiểm tra.

```powershell
$compose = @('compose', '--env-file', '.env.nt548.local', '-f', 'compose.nt548.yml')
$env:EIGHTD_SMOKE_URL = 'http://127.0.0.1:8088'
$env:EIGHTD_SMOKE_STRICT = 'true'
try {
    Remove-Item Env:EIGHTD_EXPECTED_REPORT_SHA256 -ErrorAction SilentlyContinue
    $metrics = docker run --rm --network none --entrypoint cat eightd-model:demo /app/artifacts/metrics.json | ConvertFrom-Json
    if ($LASTEXITCODE -or !$metrics.passed) { throw 'Model metrics unavailable' }
    $env:EIGHTD_EXPECTED_MODEL_VERSION = $metrics.model_version
    $env:EIGHTD_SMOKE_REPORT_ID = node ops/scripts/create-demo-report.mjs
    if ($LASTEXITCODE) { throw 'Could not create a demo report' }
    $before = node ops/scripts/smoke.mjs | ConvertFrom-Json
    if ($LASTEXITCODE -or !$before.reportSha256) { throw 'Initial smoke failed' }
    $before
    $env:EIGHTD_EXPECTED_REPORT_SHA256 = $before.reportSha256
    foreach ($attempt in 1..2) {
        docker @compose restart --no-deps backend
        if ($LASTEXITCODE) { throw 'Restart failed' }
        curl.exe --fail --silent --show-error --max-time 6 --retry 30 --retry-delay 2 --retry-all-errors --retry-max-time 150 "$env:EIGHTD_SMOKE_URL/health/ready"
        if ($LASTEXITCODE) { throw 'Backend did not recover' }
        node ops/scripts/smoke.mjs
        if ($LASTEXITCODE) { throw "Smoke failed after restart $attempt" }
    }
} finally {
    Remove-Item Env:EIGHTD_SMOKE_URL, Env:EIGHTD_SMOKE_STRICT, Env:EIGHTD_SMOKE_REPORT_ID, Env:EIGHTD_EXPECTED_MODEL_VERSION, Env:EIGHTD_EXPECTED_REPORT_SHA256 -ErrorAction SilentlyContinue
}
```

Lệnh `smoke.mjs` chờ tối đa 120 giây cho `Analyzing`. Trạng thái `Failed`, ID khác, bước trùng hoặc thiếu nội dung sẽ dừng phép kiểm. Mã SHA-256 gồm ID, trạng thái và nội dung của tám bước xếp theo thứ tự. Nếu bỏ chế độ strict và không có ID, lệnh chỉ kiểm tra nhanh báo cáo đầu tiên. Để dừng và giữ volume, chạy `docker compose --env-file .env.nt548.local -f compose.nt548.yml stop`.

### Trạng thái tích hợp trên PR #2

- **R2.** [Compose](../compose.nt548.yml) và [K3s](k8s/workloads.yaml) đã bật `NT548_RELEASE_GATE=true`. [Migration](runtime/backend.mjs) tạo hàng `nt548_release_gate(id=1)` nếu thiếu. Khi đóng, bốn action phân tích trả `503 ANALYSIS_DRAINING`. Thử nghiệm trên Compose kiểm tra tiếp nhận, đọc, health và phân loại. Cần chuẩn bị riêng bản nền EC2 trước khi chạy [release-academy.sh](scripts/release-academy.sh).
- **Thử tác vụ đang chạy.** Chỉ trên demo bật gate cùng `MOCK_LLM=true`, có thể đặt `NT548_TEST_ANALYSIS_DELAY_MS=15000` trước khi khởi động. Giới hạn là 30 giây. Gỡ biến khi đo tải. Khi bật gate, khởi động Pod mới sẽ giữ các hàng `Analyzing`. Nếu Pod cũ chết, kiểm tra log và ID trước khi xử lý tác vụ kẹt.
- **M2.** `set-release.mjs` nhận `GITHUB_SHA` của ứng dụng và `EIGHTD_RELEASE_ARTIFACT_DIR` chứa `model-metrics.json`, `image-ids.json` cùng `nt548-registry-digests.txt` trên Academy. K3d dùng tag `local-<12 ký tự đầu của ID image>` và có thể bỏ tệp registry. Lưu `release.json` cùng kustomization. Bản ghi có `appSha`, `images`, `imageIds`, `imageDigests`, `modelVersion`, `modelSha256`. Khi rollback, đọc lại metadata của revision đã phục hồi để xác minh. Giữ nguyên ID và SHA-256 của báo cáo. Không dùng mã model từ bản lỗi.
- **O và K.** Alertmanager đã gửi thông báo tới receiver nội bộ trong cụm thử. [Minh chứng](VERIFICATION.md) tách biệt kết quả k6 của Compose và dữ liệu đọc liên tục trong k3d. [Đối chiếu bằng Python](submission/evidence/README.md#doi-chieu-k6) không tạo tải mới.
- **B.** Đã [phục hồi bản S3](submission/evidence/tv2-b1b2-s3-20261220T095303Z/restore-result.json) vào Docker trong 41 giây. Xem [lưu ý khi thử lại](backup/README.md).

## Chạy lại các cổng DevSecOps trên máy local

Các lệnh Checkov và Trivy dùng cùng tiêu chí với CI. Checkov kiểm tra cả cấu hình đồ án và một mẫu phải bị từ chối. Quét Trivy sau khi đã build ba image Compose.

```powershell
$infra = (Resolve-Path 'ops/terraform').Path
$checks = (Resolve-Path 'ops/scripts').Path
docker run --rm --entrypoint python -v "${infra}:/infra:ro" -v "${checks}:/checks:ro" `
    bridgecrew/checkov:3.2.495 /checks/check-iac.py --infra /infra
if ($LASTEXITCODE -ne 0) { throw 'Checkov did not pass' }

New-Item -ItemType Directory -Path 'ops/.local' -Force | Out-Null
$evidence = (Resolve-Path 'ops/.local').Path
foreach ($service in 'backend', 'frontend', 'model') {
    docker save "eightd-${service}:demo" -o "ops/.local/${service}.tar"
    if ($LASTEXITCODE -ne 0) { throw "Could not export $service" }
    docker run --rm -v "${evidence}:/evidence" -v eightd-nt548-trivy:/root/.cache/trivy `
        aquasec/trivy:0.66.0 image --input "/evidence/${service}.tar" --scanners vuln `
        --severity CRITICAL --ignore-unfixed --exit-code 1 --format json --output "/evidence/trivy-${service}.json"
    if ($LASTEXITCODE -ne 0) { throw "Trivy rejected $service" }
}
```

## Chạy K3s và diễn tập rollback local

Cần k3d, kubectl, Python 3 và PowerShell 7. Cụm mới dùng cổng API `127.0.0.1:6550`. Lần đầu có thể mất vài phút để tải image. Sau khi build đủ ba image Compose:

```powershell
pwsh -File ops/scripts/local-k3s.ps1 -K3d k3d -VerifyRollback
$env:KUBECONFIG = (Resolve-Path ops/.local/kubeconfig.yaml).Path
kubectl -n eightd-demo get pods,pvc
kubectl -n argocd get application eightd
kubectl -n eightd-demo port-forward svc/frontend 8089:8080
```

Trong terminal thứ hai, sử dụng cùng kubeconfig để mở dashboard:

```powershell
$env:KUBECONFIG = (Resolve-Path ops/.local/kubeconfig.yaml).Path
kubectl -n eightd-demo port-forward svc/grafana 13000:3000
```

App ở [cổng 8089](http://127.0.0.1:8089). Dashboard ở [cổng 13000](http://127.0.0.1:13000/d/nt548-8d). Script tạo repo GitOps local trong `ops/.local`, tạo báo cáo mới qua API, thay Pod PostgreSQL, rồi kiểm tra lại đúng báo cáo đó sau commit gây lỗi và commit hoàn tác. File `ops/.local/gitops-evidence.json` lưu ba revision, ID báo cáo, phiên bản mô hình và thời gian phục hồi khi nghiệm thu qua.

Kịch bản lỗi chạy trong cụm demo riêng. Backend trả HTTP 503 cho API báo cáo nhưng vẫn phản hồi health. Việc khôi phục được điều khiển qua Git. Volume dữ liệu local giúp dữ liệu tồn tại qua lần thay Pod trên cùng node. Tình huống mất node và phục hồi database từ backup nằm ngoài phần rollback ứng dụng.

## Kiểm tra cổng chất lượng mô hình

Data CSV gồm các tình huống mô phỏng bằng tiếng Anh và tiếng Việt, với tập huấn luyện và kiểm thử cố định. Ngưỡng mặc định là F1-macro 0,70. Chạy bằng Python 3.12 trong môi trường ảo:

```powershell
python -m pip install -r ops/ml/requirements.txt
python ops/ml/train.py --output ops/ml/artifacts/accepted
python ops/ml/verify_artifacts.py ops/ml/artifacts/accepted
python ops/ml/train.py --majority-baseline --output ops/ml/artifacts/rejected
```

Lần thứ hai phải trả mã 2, ghi metrics và không sinh `model.joblib`. Điểm đo mô hình chỉ mô tả tập dữ liệu demo. Gợi ý trong UI hỗ trợ người xem phân loại, không tự thay đổi báo cáo.

## Kịch bản trình bày local

1. Mở [minh chứng kiểm thử](VERIFICATION.md) và đối chiếu quy trình build, kiểm thử, Checkov và Trivy với workflow.
2. Mở một báo cáo trong 8D Copilot, bấm **Suggest defect group**, rồi chỉ ra phiên bản mô hình và cổng F1-macro.
3. Dựng cụm trước buổi demo bằng lệnh trên bỏ cờ `-VerifyRollback`. Mở Grafana, rồi chạy lại với `-VerifyRollback` và theo dõi **Reports API status code** khi Argo CD đồng bộ revision lỗi và revision hoàn tác.
4. Đối chiếu ID báo cáo trong log sau khi thay Pod PostgreSQL và sau rollback. Dùng `gitops-evidence.json` để trình bày ba revision và thời gian khôi phục.

## AWS và GitHub khi được phép triển khai

Đọc [điều kiện triển khai TV2](TV2-AWS-HANDOFF.md) trước khi ghi lên AWS. Môi trường của môn dùng [hướng dẫn AWS Academy](ACADEMY.md), với GitHub-hosted runner kiểm tra bản build và runner trên EC2 thực hiện GitOps. Các bước dưới đây áp dụng khi tài khoản AWS cho phép tạo IAM role và định danh OIDC.

1. Xác nhận về quyền chia sẻ repo và các gói đi kèm, tạo repo và registry riêng cho đồ án. Cấp cho cluster quyền đọc image, cho Argo CD quyền đọc nhánh GitOps, và giới hạn đường truy cập demo qua đường hầm SSH. Mô hình xác thực demo và các dịch vụ dữ liệu dùng trong phạm vi riêng.
2. Tạo `ops/terraform/demo.tfvars` từ file ví dụ, dùng đăng nhập AWS qua profile, chạy init, validate, plan. Sau khi đối chiếu tài nguyên và chi phí, áp dụng plan để lấy IP và ID instance.
3. Dùng Ansible với inventory chỉ chứa IP của demo node. Cài Argo CD và tạo Secret demo trên cụm. Xác nhận EC2 xuất hiện trong AWS Systems Manager trước khi dùng workflow kiểm tra qua SSM.
4. Đưa ba image tốt đầu tiên lên registry đã duyệt, chuẩn bị `gitops-demo` với `ops/k8s` và dùng `ops/scripts/set-release.mjs` để ghi digest vào kustomization. Tạo Application `eightd` bằng `ops/scripts/kube-demo.mjs application REPO_URL gitops-demo` rồi kiểm tra phiên bản đầu tiên.
5. Trong GitHub Actions, tạo environment `nt548-demo` và cấu hình các biến `NT548_AWS_REGION`, `NT548_INSTANCE_ID`, `NT548_AWS_ROLE_ARN`, `NT548_SMOKE_DOCUMENT`. Role OIDC dùng đúng subject của repo và environment đã cấp quyền. Environment chỉ cho phép nhánh đồ án. Bật `ENABLE_NT548_RELEASE=true` sau khi bản GitOps đầu tiên đã qua smoke test. Một lần push lên nhánh đồ án sẽ kích hoạt `NT548 release`. Để chọn `simulate_fault` khi chạy thủ công, workflow phải có trên nhánh mặc định của repo đồ án. [Tài liệu GitHub Actions](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/manually-run-a-workflow).

Workflow kiểm tra bản đang chạy trước khi cập nhật GitOps. Sau thay đổi, workflow chờ revision mới, kiểm tra nghiệp vụ và hoàn tác commit nếu phép thử thất bại. Khi bên khác đã cập nhật GitOps trong lúc kiểm tra, workflow dừng để xem lại revision. Một lượt rollback đã khôi phục vẫn đánh dấu bản phát hành lỗi là thất bại.

## Tài liệu tham khảo

- [CAP PostgreSQL](https://cap.cloud.sap/docs/guides/databases/postgres)
- [Argo CD automated sync](https://argo-cd.readthedocs.io/en/stable/user-guide/auto_sync/)
- [K3s storage](https://docs.k3s.io/add-ons/storage)
- [OIDC AWS cho GitHub Actions](https://docs.github.com/en/actions/how-tos/secure-your-work/security-harden-deployments/oidc-in-aws)
- [Phân loại văn bản và đánh giá với scikit-learn](https://scikit-learn.org/stable/auto_examples/model_selection/grid_search_text_feature_extraction.html)
