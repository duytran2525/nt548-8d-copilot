# Đánh giá đồ án NT548.R12 · 8D Copilot

**19/12/2026 · [Mã nguồn 865ea90](https://github.com/duytran2525/nt548-8d-copilot/commit/865ea90b3f1b76dbd47eab52b97e9041dadedef0) · Nhánh nt548/8d-devops**

> Đây là đánh giá tại mốc gốc ngày 19/12. Xem [12 ca nghiệm thu](superpowers/plans/2026-12-19-nt548-8d-copilot.md#nghiem-thu) và [biên bản ngày 20/12](../ops/VERIFICATION.md) cho PR #2. Kết quả AWS của bản gốc không xác nhận EC2 của phiên bản mới.

**Kết luận tại mốc gốc.** Nhóm đã triển khai thành công luồng chính trên AWS Academy. Có thể diễn tập bảo vệ ngay với các minh chứng đã lưu. Hai việc kỹ thuật đáng làm nhất trước khi nộp là xác minh một báo cáo thực sự hoàn thành sau cập nhật và truy xuất đúng phiên bản mô hình đã vượt qua kiểm thử. Giữ K3s hiện tại để tập trung vào hai việc này.

Ước lượng **80–85% mức sẵn sàng bảo vệ** dựa trên năm phần nhóm tự đặt trong báo cáo, khả năng lặp lại demo và tình trạng hồ sơ nộp. Đây là nhận định kỹ thuật. Chưa thấy thang chấm chính thức của giảng viên. Xem [lộ trình 7 ngày](LO_TRINH_7_NGAY_NT548.md) để biết thứ tự ưu tiên và phân công hiện tại cho TV1 và TV2.

## 1. Bằng chứng hiện có

| Phần | Đã kiểm tra | Giới hạn khi trình bày |
|---|---|---|
| AWS, Terraform, Ansible | [Cấu hình](../ops/terraform/main.tf) và [biên bản nhóm](../ops/VERIFICATION.md) mô tả 8 tài nguyên, EC2 t3.large, 28 tác vụ Ansible và K3s. Job kiểm tra hạ tầng trên GitHub đã đạt. | Các con số apply và playbook lấy từ biên bản nhóm. Cần có log hoặc hình chụp tương ứng khi bảo vệ. Một node là điểm lỗi đơn. |
| CI và DevSecOps | [Workflow](../.github/workflows/nt548-ci.yml) chạy Jest, build và thử Compose, Checkov, Trivy. Ba JSON Trivy tải về ghi nhận 0 phát hiện trong bộ lọc. | Trivy chặn mức CRITICAL có bản vá. [Checkov](../ops/scripts/check-iac.py) chỉ chọn ba quy tắc. Nêu đúng phạm vi khi công bố kết quả. |
| GitOps và CD | [Triển khai thành công](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/46615229082) và [diễn tập lỗi](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/46622539923) ngày 01/12. Runner nhập ba image từ artifact đã kiểm tra, cập nhật Git nội bộ để Argo CD đồng bộ. Bản sao được đẩy lên GHCR. | [Workflow Academy](../.github/workflows/nt548-academy.yml#L23) cần kích hoạt thủ công và biến bật triển khai. Những bước còn lại tự động. Workflow release qua OIDC là đường khác, các lần gần đây đều bị bỏ qua. |
| Vận hành | [Log AWS đã trích](minh-chung-nt548/46622539923/deploy-excerpt.txt) xác nhận Argo CD báo Healthy nhưng API trả 503, Git tự hoàn tác và kiểm tra lại thành công sau 49 giây. Có [dashboard](../ops/k8s/observability/eightd.json) theo dõi probe HTTP. | 49 giây tính từ lúc bắt đầu hoàn tác tới khi kiểm tra lại đạt. Đây là một ca lỗi có chủ đích. Chưa đo toàn bộ thời gian gián đoạn từ phía người dùng. |
| MLOps | Mô hình TF-IDF và logistic regression huấn luyện trên 48 mẫu, kiểm tra trên 15 mẫu mô phỏng. Đối chứng bị chặn đúng ngưỡng. | Phân loại nhóm lỗi là mô hình riêng. [Backend demo](../ops/k8s/workloads.yaml) bật `MOCK_LLM=true`. F1 của bộ phân loại không nói lên chất lượng sinh báo cáo D1–D8. |

[Lượt CI đồ án thành công gần nhất](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/46640023850) chạy trên `2b931c8`. Lượt Academy nêu trên chạy trên `5c5e900`. So với lượt Academy, thư mục `ops/` và hai workflow CI, Academy ở mốc `865ea90` không đổi. Các lượt chạy giữa tháng 12 chủ yếu thuộc Lab 1–3. Commit `865ea90` có `[skip ci]`. Cần ghi riêng mã phiên bản đã kiểm thử khi nộp.

## 2. Các việc nên làm theo thứ tự

### 1 · Kiểm tra đúng kết quả phân tích qua lần cập nhật

[CI](../.github/workflows/nt548-ci.yml#L38) tạo báo cáo, đọc ID rồi restart backend. [Smoke test](../ops/scripts/smoke.mjs#L19) chỉ yêu cầu trường ID. Trên Academy, [lệnh verify](../ops/scripts/academy-node.sh) không truyền ID nên truy vấn lấy báo cáo đầu tiên. Trong log ngày 01/12 cùng một ID xuất hiện trước và sau rollback, nhưng script không ràng buộc hai ID phải giống nhau.

Thử nghiệm dùng script thật với phản hồi HTTP giả lập. Khi giữ nguyên ID và gợi ý nhóm lỗi hợp lệ, cả `Analyzed`, `Failed` và `Analyzing` đều báo đạt. HTTP 503 bị chặn đúng. [Kết quả và đoạn mã tái hiện](minh-chung-nt548/smoke-local.json). Thử nghiệm này xác nhận lỗ hổng kiểm thử. Chưa có bằng chứng một báo cáo bị hỏng trong lần chạy AWS.

Rủi ro liên quan trực tiếp đến [backend một replica dùng Recreate](../ops/k8s/workloads.yaml#L65). [Tác vụ phân tích chạy trong tiến trình](../srv/src/services/eightDService.ts#L129), và khi khởi động [hàm dọn tác vụ](../srv/src/domain/eightd/eightDRepository.ts#L462) đánh dấu mọi báo cáo đang phân tích thành Failed.

**Điều kiện nghiệm thu đề xuất**

- Tạo một báo cáo mẫu, chờ hoàn tất với giới hạn thời gian và kiểm tra các bước dự kiến. Lưu ID cùng một số trường nghiệp vụ. Sau restart và rollback phải đọc lại đúng ID, trạng thái và dữ liệu. Thêm ca âm với Failed và quá hạn.
- Tách thử nghiệm thứ hai cho lúc đang phân tích. Tạm ngừng nhận việc mới, chờ việc cũ kết thúc trước khi thay Pod. Nếu hết thời hạn thì hủy cập nhật và mở lại tiếp nhận. Chỉ chuyển sang chạy nhiều replica khi đã xử lý quyền sở hữu tác vụ.

### 2 · Nối kết quả huấn luyện với phiên bản phục vụ

Trong cùng lượt `46622539923`, [metrics của job model](minh-chung-nt548/46622539923/nt548-model-metrics/accepted/metrics.json) ghi `7fa79ce491a8da1b`, còn [smoke test Compose của job app](minh-chung-nt548/46622539923/nt548-app-evidence/smoke.json) trả `7a2e069ac51d9c5b`. Hai bước huấn luyện riêng ở [CI](../.github/workflows/nt548-ci.yml) và [Dockerfile](../ops/docker/model.Dockerfile). Cả hai đều có ngưỡng F1. Mã khác nhau cho thấy chưa thể dùng một tệp metrics để chứng minh chính xác model của image khác. Chưa đủ căn cứ kết luận dự đoán khác nhau.

**Điều kiện nghiệm thu.** Huấn luyện một lần, chuyển model và metrics đã đạt sang bước đóng gói. Hoặc giữ huấn luyện trong image rồi xuất đúng metrics từ image đó. Đối chiếu hash khi khởi động và kiểm tra API trả đúng phiên bản dự kiến cho từng revision. [Smoke test hiện chỉ kiểm tra định dạng 16 ký tự hex](../ops/scripts/smoke.mjs#L34). Thử sai phiên bản phải khiến pipeline dừng.

### 3 · Chốt hồ sơ nộp và phương án demo dự phòng

- [Báo cáo tại 865ea90](https://github.com/duytran2525/nt548-8d-copilot/blob/865ea90b3f1b76dbd47eab52b97e9041dadedef0/ops/submission/NT548-8D-Copilot-Bao-cao.docx) còn trống tên giảng viên, nhóm và bảng thành viên/MSSV. [Slide](../ops/submission/NT548-8D-Copilot-Slide.pptx) gồm 8 trang, bìa chưa điền nhóm. Thêm phân công và ghi rõ phần kế thừa từ hackathon.
- Bổ sung ảnh app, trạng thái Argo CD, lỗi 503 và đồ thị Grafana cùng thời điểm. Ghi mã commit và số lượt chạy. Cập nhật [biên bản](../ops/VERIFICATION.md) với lần chạy 01/12 bên cạnh lượt tháng 11.
- Repo riêng tư. Chuẩn bị ảnh, log rút gọn và video ngắn dự phòng nếu AWS Academy hoặc runner ngoại tuyến. Dùng dữ liệu mẫu, che thông tin đăng nhập. [Hướng dẫn mở lại môi trường](../ops/ACADEMY.md).

### 4 · Nếu còn thời gian

1. Thêm quy tắc cảnh báo API báo cáo mất khả dụng, ghi thời điểm phát hiện và hết cảnh báo. Đo tỷ lệ 5xx và độ trễ p95 bằng tải lặp lại. [Prometheus hiện thu thập probe](../ops/k8s/observability/prometheus.yml) theo chu kỳ 5 giây.
2. Sao lưu PostgreSQL ra ngoài node rồi khôi phục vào DB riêng. Đối chiếu báo cáo, các bước và lịch sử duyệt. PVC qua lần thay Pod mới chứng minh khả năng giữ dữ liệu trên cùng node.
3. Giữ demo qua tunnel SSM. [Proxy](../ops/runtime/frontend.conf.template) tự cấp quyền demo cho request thiếu Authorization. Thay cơ chế này bằng xác thực theo người dùng trước khi cân nhắc mở public.

## 3. Kiểm tra trên máy TV1 ngày 19/12

| Phép kiểm | Kết quả |
|---|---|
| TypeScript ở thư mục gốc và Jest | Typecheck đạt. 52 bộ đạt, 1 bộ Graph bỏ qua, 1.446 kiểm thử đạt và 22 bỏ qua. |
| Frontend với VITE_NT548_DEMO=true | TypeScript và Vite build thành công. Vite cảnh báo gói JavaScript chính khoảng 6,08 MB sau rút gọn, 1,47 MB khi gzip. Có thể tách các trang ít dùng nếu mở demo chậm. |
| Huấn luyện và đối chứng | F1-macro 1,000 và 0,167. Bản dưới ngưỡng 0,70 trả mã 2, không tạo model. |
| Manifest | Đọc được YAML. Thử `set-release.mjs` trên bản tạm ở ba trạng thái bình thường, gắn lỗi và gỡ lỗi đều đạt. |
| Phạm vi xác minh | Không tìm thấy Docker CLI và kubectl trong PATH của Windows hoặc Ubuntu WSL đã kiểm tra. Chưa dựng lại Compose, K3s hoặc AWS trong phiên này. |

**Minh chứng đi kèm.** [Thư mục của lượt chạy 46622539923](minh-chung-nt548/46622539923/) gồm trích log triển khai, kết quả smoke test, metrics của mô hình đạt và [đối chứng bị chặn](minh-chung-nt548/46622539923/nt548-model-metrics/rejected/metrics.json), cùng [digest các image](minh-chung-nt548/46622539923/nt548-registry-evidence/nt548-registry-digests.txt). Các tệp Trivy gốc thuộc artifact của [lượt chạy trên GitHub Actions](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/46622539923).
