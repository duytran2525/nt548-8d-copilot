# 8D Copilot · Lộ trình 7 ngày và kịch bản bảo vệ NT548.R12

**Nhóm 4 · 3 thành viên · 2 phần việc · 5 hạng mục**

[12 ca nghiệm thu](superpowers/plans/2026-12-19-nt548-8d-copilot.md#nghiem-thu) · [Biên bản và số đo](../ops/VERIFICATION.md) · [Bàn giao AWS cho TV2](../ops/TV2-AWS-HANDOFF.md) · [Kịch bản 7 phút](#bao-ve)

**Cập nhật ngày 20/12/2026.** Đã có minh chứng CI, Compose, K3s cục bộ và khôi phục bản sao từ S3 thật. TV2 tiếp tục với EC2, tập trung vào ca đang phân tích, hết hạn chờ và hoàn tác sau lỗi 503. Đọc tài liệu bàn giao trước khi thay đổi môi trường.

Phần kế hoạch dưới đây giữ nguyên mục tiêu, dự toán và [hiện trạng ban đầu](DANH_GIA_NT548_8D_COPILOT.md) ngày 19/12 tại `865ea90`. TV1 và TV2 chỉ hai phần việc theo môi trường. Nhóm chưa phân công theo tên.

## Nhóm cần chứng minh điều gì?

**Một kỹ sư đang chờ báo cáo 8D. Khi nhóm cập nhật hệ thống, công việc đã nhận phải hoàn tất. Nếu bản mới hỏng, nhóm phải phát hiện, quay lại bản tốt, xác minh đúng báo cáo và đúng mô hình. Nếu mất dữ liệu, nhóm phải phục hồi được từ bản sao ngoài máy.**

Mục tiêu 9–10 là định hướng để chọn chất lượng minh chứng. Các ngưỡng dưới đây do nhóm đề xuất để tự nghiệm thu, chưa có rubric chính thức của giảng viên. Chốt ngưỡng trước khi chạy chính thức. Nếu không đạt, nêu kết quả, nguyên nhân và thử nghiệm khắc phục.

### Nền tảng hiện có

- [Lượt AWS ngày 01/12](https://github.com/duytran2525/nt548-8d-copilot/actions/runs/46622539923) phát hiện 503 khi Argo CD báo Healthy, sau đó tự hoàn tác trong **49 giây**. Mốc đo bắt đầu khi hoàn tác. Chưa có số đo gián đoạn liên tục từ phía người dùng.
- [Thử nghiệm với API giả lập](minh-chung-nt548/smoke-local.json) cho thấy kiểm tra hiện tại chấp nhận cả báo cáo Failed. Trong cùng lượt CI, [job huấn luyện](minh-chung-nt548/46622539923/nt548-model-metrics/accepted/metrics.json) và [job Compose](minh-chung-nt548/46622539923/nt548-app-evidence/smoke.json) trả hai mã mô hình khác nhau.
- Giữ AWS Academy, một EC2 chạy K3s, Argo CD, GitHub Actions, PostgreSQL 16 và pgvector. Demo riêng qua SSM, namespace `eightd-demo`, dữ liệu tổng hợp. LLM chạy giả lập. Dịch vụ gợi ý nhóm lỗi chạy mô hình scikit-learn thật.
- Cụm một node có thể gián đoạn khi mất máy. Giới hạn cam kết ở cập nhật có kiểm soát và phục hồi từ bản sao. Không đưa EKS, hàng đợi phân tán, huấn luyện liên tục hay nhiều vùng khả dụng vào tuần này.

## Phần 1 · TV1 phụ trách mã và kiểm thử, không cần cài thêm

Dùng Git, GitHub CLI, Node.js 22, bộ Jest và TypeScript đã có trong repo, Python 3.13, scikit-learn, joblib và PyYAML. Không cần chạy Docker, Kubernetes, k6, AWS CLI, Flask hay cài thêm gói npm/pip trên máy TV1. Khi một thay đổi cần môi trường Linux, container hoặc thư viện mới, TV2 hoặc CI chạy phần đó.

| Ưu tiên | TV1 làm | Bàn giao cho TV2 | Giờ dự kiến |
|---|---|---|---:|
| 1 | **R1** · Sửa kiểm tra báo cáo, bao gồm Failed, quá hạn, sai ID, thiếu hoặc trùng bước D1–D8 | `smoke.mjs`, helper, test giả lập và cách truyền ID/hash | 4 |
| 2 | **R2** · Viết logic tạm ngừng nhận phân tích mới, điều kiện nhận lại và unit test | Mã CAP và test cho 4 action, mô tả giao dịch DB cần thử thật | 5 |
| 3 | **M1–M2** · Kiểm tra hash mô hình, ngưỡng F1, đối chứng, phiên bản kỳ vọng và định dạng `release.json` | Validator Python độc lập với Flask, kiểm tra Node, thay đổi CI và định dạng artifact | 5 |
| 4 | **K1–K2 và O2** · Soạn kịch bản k6, viết bộ so sánh JSON và quy tắc cảnh báo từ probe có sẵn | Gửi kịch bản k6 ngay ngày 1. Gửi rule và dữ liệu thử trước ngày 3 | 3 |
| 5 | **E1** · Đọc log, lập bảng trước/sau, tổng hợp báo cáo và slide | Bảng nghiệm thu, link run, đề mục trình bày, danh sách thiếu bằng chứng | 3 |

**Làm ngay trong 90 phút đầu.** Chạy các lệnh dưới ở thư mục gốc. Mở [bằng chứng ca Failed](minh-chung-nt548/smoke-local.json) và [script kiểm tra hiện tại](../ops/scripts/smoke.mjs). Chốt ID, mẫu JSON và hai endpoint. Gửi bản k6 tối thiểu cho TV2 để lấy số liệu gốc trước khi triển khai thay đổi.

```powershell
git status -sb
npm.cmd run typecheck
npm.cmd test -- --runInBand
python ops/ml/train.py --output ops/ml/artifacts/tv1-accepted
python ops/ml/train.py --majority-baseline --output ops/ml/artifacts/tv1-rejected
```

Mốc tham khảo là 1.446 test đạt, 22 Graph bỏ qua, F1 chính 1,00 và đối chứng khoảng 0,167. Lệnh cuối **phải trả mã 2** và không tạo `model.joblib`. Mã định danh model local có thể khác Linux. Luôn so phiên bản trong cùng một luồng phát hành. Nếu máy thiếu thư viện khi đổi nhánh, giao phép kiểm đó cho CI hoặc TV2.

## Phần 2 · TV2 phụ trách máy chạy thử và hạ tầng

Chỉ một máy cần đủ công cụ. TV2 kiểm tra những gì đã có trên máy mình và chỉ cài phần còn thiếu. Nếu có sẵn máy đã triển khai thành công trước đây, ưu tiên dùng lại.

| Khi cần | Công cụ trên máy TV2 | Mục đích |
|---|---|---|
| Ngày 1, demo local | Docker Desktop với Linux containers hoặc Docker Engine và Compose v2, k6 | Dựng app, PostgreSQL và model. Đo tải bản gốc |
| Ngày 1–2, chạy K3s local | kubectl, k3d, PowerShell 7, Git, Node.js 22 và Python 3 | Chạy `ops/scripts/local-k3s.ps1`. Kiểm tra `kubectl` có sẵn trước khi cài riêng |
| Khi dùng AWS | AWS CLI v2, profile Academy tạm thời và Session Manager Plugin nếu mở tunnel SSM | Kiểm quyền S3, mở app và Grafana. Cần đúng thông tin EC2 trong `ops/.local/academy/resources.json` |
| Khi chạy backup và kiểm tra cấu hình | Bash trên Linux/WSL. Dùng pg_dump/pg_restore từ PostgreSQL 16 trong container, promtool/amtool từ container hoặc CI | Tránh cài từng dịch vụ lên máy. Chạy lệnh AWS và Docker trong môi trường có quyền tương ứng |
| Chỉ khi cần dựng lại hoặc cập nhật hạ tầng | Terraform, Ansible trên Linux/WSL hoặc runner phù hợp | Kiểm tra IaC, dựng lại máy hoặc cập nhật helper trên node |

| Ưu tiên | TV2 làm | Bàn giao cho TV1 | Giờ dự kiến |
|---|---|---|---:|
| 1 | **P0, K1–K2** · Dựng môi trường và chạy k6 trước/sau trên cùng máy, cùng URL | 3 JSON gốc, 3 JSON mới, mã commit, thông số môi trường | 4 |
| 2 | **R1–R3** · Nối kiểm tra vào Compose, kiểm thử PostgreSQL, thực hiện RollingUpdate, thử lỗi và rollback | Log ID/hash trước–sau, thời điểm lỗi và phục hồi, video | 7 |
| 3 | **M1–M2** · Đóng gói model và kết nối pipeline với bản thực tế trên cụm | Metrics từ image, digest, mã model API và bản hoàn tác | 2 |
| 4 | **O2** · Dùng dashboard sẵn có, cấu hình Alertmanager và receiver nội bộ, thử cảnh báo | Ảnh Grafana và hai mốc firing/resolved | 3 |
| 5 | **B1–B2** · Backup thủ công lên S3, restore vào DB thử riêng, kiểm dữ liệu và sai hash | Kết quả đối chiếu, thời gian restore và giới hạn quyền lab | 4 |

**Làm ngay trong 90 phút đầu.** Kiểm tra `docker version`, `docker compose version`, `kubectl version --client`, `k3d version` và `k6 version`. Dựng [Compose theo README](../ops/README.md) tại mốc `865ea90`. Gửi TV1 trạng thái môi trường, ID báo cáo mẫu và kết quả smoke đầu tiên đã lọc. Nếu thiếu quyền AWS, tiếp tục local để không chặn ngày 1.

## Phối hợp trong một tuần

Giả định mỗi người có 4 giờ/ngày trong 6 ngày đầu và 2 giờ ngày cuối. Tổng **52 giờ công** gồm 40 giờ thực hiện, 8 giờ dự phòng và 4 giờ tổng duyệt. Thời gian từng mục là ước lượng khi tận dụng code hiện có. Nếu phải dựng lại hạ tầng, ưu tiên hoàn thành một luồng demo ổn định trước.

**Phạm vi chính.** Giữ cả năm hạng mục. Một cảnh báo nghiệp vụ có đủ hai trạng thái, một bài tải chuẩn lặp lại và một lần restore thật là mức ưu tiên trong tuần này. **O1 mở rộng** với `prom-client`, panel tùy chỉnh, CPU/RAM, bài stress và lập lịch backup chuyển sang phần tùy chọn. Chỉ TV2 hoặc CI chạy thử thư viện mới. Không bỏ kiểm tra sai báo cáo, sai model và an toàn DB đích.

**Tránh sửa trùng file.** TV1 giữ `smoke.mjs`, logic CAP, `ops/ml/`, `set-release.mjs`, `ops/perf/`, hai workflow CI/Academy, file rule và test rule. TV2 giữ Dockerfile, Compose, script triển khai local/AWS, các manifest K3s còn lại và `ops/backup/`. TV2 gửi thông tin tích hợp để TV1 cập nhật workflow. Bàn giao qua commit/PR và artifact hoặc tệp đã lọc. Không truyền khóa hay file dump.

| Ngày | Phần 1 · TV1 không cài thêm | Phần 2 · TV2 có môi trường chạy | Mốc chung |
|---|---|---|---|
| **1** | Gửi k6 tối thiểu, tái hiện ca Failed và viết test R1 | Dựng bản gốc, xác nhận runner, S3 và dùng thử k6 | Thống nhất hai endpoint, ID mẫu, thông số tải và commit gốc |
| **2** | Hoàn thiện R1, bắt đầu logic R2 và test model | Đo 3 lượt gốc trước khi cập nhật. Chạy thử R1 trên Compose, chuẩn bị K3s | Lưu 3 JSON và log chặn báo cáo sai |
| **3** | Gửi R2, rule cảnh báo và kiểm tra model. Chốt biến môi trường với TV2 | Thử R2 với DB thật, nối rule vào Prometheus, tạo backup và xác minh tải lại | Biết rõ ca nào đạt, ca nào đang chờ quyền |
| **4** | Nối CI, chốt metadata của model và kiểm tra phiên bản cũ khi rollback | Chạy image mới, triển khai bản nền có gate, diễn tập rollout và restore thử | Có một vòng tích hợp local. Ngừng thêm tính năng |
| **5** | Đọc log và so sánh k6, ghi nhận lỗi hoặc sai lệch | Đo 3 lượt mới, thử cập nhật trong lúc phân tích, 503 và cảnh báo. Chốt restore | Gửi log, JSON, ảnh và video theo từng run |
| **6** | Sửa lỗi logic, hoàn thiện báo cáo, slide và kết quả | Chạy lại ca chưa đạt, quay video dự phòng và kiểm tra khả năng tái lập | Chốt commit nộp và kiểm tra chéo minh chứng |
| **7** | Trình bày bài toán, test nghiệp vụ, model và so sánh | Trình bày triển khai, đo tải, cảnh báo, rollback và phục hồi DB | Tổng duyệt, kiểm tra hồ sơ, hoàn trả tài nguyên demo theo quy định lab |

**Thứ tự trên cụm ngày 5.** Bản tốt → tải ổn định → cập nhật khi có tác vụ → diễn tập lỗi và rollback → xác nhận dịch vụ ổn định → thử phục hồi riêng. Tách thời gian từng thử nghiệm. TV2 lưu bản thô trong `ops/.local/evidence/<run-id>/`. TV1 chỉ nhận log đã lọc và số liệu, kèm mã nguồn, môi trường, revision GitOps, thời gian UTC, report ID mẫu và model version.

## Năm tiêu chí tự nghiệm thu

| Mã | Hạng mục và điều kiện đạt | Minh chứng cần lưu |
|---|---|---|
| **R** | 3/3 lượt cập nhật có kiểm soát vẫn giữ đúng báo cáo đã nhận, trạng thái Analyzed và đúng 8 mã D1–D8 duy nhất. Yêu cầu mới trong lúc tạm ngừng bị từ chối có chủ đích. Khi hết hạn chờ thì bản cũ vẫn phục vụ. Thử bản lỗi 503 phải tự hoàn tác, mục tiêu dưới 90 giây kể từ khi bắt đầu revert | ID, trạng thái, dấu kiểm nội dung, commit trước/sau, log rollout, truy vấn tại giao diện người dùng |
| **M** | Mô hình phải có F1-macro ≥ 0,70 trên tập cố định, đối chứng bị chặn. Mã model và hash nhất quán xuyên suốt huấn luyện, image, API, cả sau rollback | Metrics, digest image, phiên bản theo revision, log từ chối sai phiên bản |
| **O** | API báo cáo trả lỗi liên tục dù health xanh. Với lỗi kéo dài ít nhất 30 giây, mục tiêu nhận cảnh báo trong 30 giây từ mẫu lỗi đầu và nhận tin phục hồi trong 60 giây từ mẫu tốt đầu | Dashboard, mốc UTC, log hai thông báo của bên nhận |
| **K** | Ở mức chuẩn 10 yêu cầu/giây trên cùng hệ thống thử, mỗi lượt 120 giây đo sau làm nóng. p95 đọc dưới 500 ms, p95 gợi ý dưới 1.000 ms, lỗi dưới 1%, không bỏ lượt. Lặp 3 lần mỗi phiên bản | Tóm tắt JSON từng lượt, bảng số đo, tải thực đạt, mô tả đường mạng |
| **B** | Bản dump PostgreSQL lên S3 riêng tư, tải ngược và khôi phục DB trống riêng trong mục tiêu 10 phút. Khớp ID, dữ liệu D1–D8 và lịch sử duyệt. Dump hỏng bị chặn | Dấu kiểm, mốc snapshot, phiên bản object nếu có, log restore, kết quả so sánh và thời gian |

Ưu tiên khi trễ tiến độ là **R và M**, sau đó giữ một cảnh báo thực, một phép đo tải lặp lại và một lần khôi phục thật. Cắt các biểu đồ phụ, bài stress, tự động lập lịch sao lưu và thử nghiệm mở rộng trước.

## Các điểm cần chốt sớm

- **Cuối ngày 1.** TV2 kiểm tra máy tích hợp. Nếu chưa chạy được, chuyển sang máy nhóm đã có Docker/k3d hoặc runner có sẵn. TV1 vẫn làm trên máy hiện tại. Kiểm tra tín dụng và thời gian phiên Academy, quyền dùng S3, tunnel, runner và biến `ENABLE_NT548_ACADEMY`. Nếu có `NT548_GITOPS_REPOSITORY`, đối chiếu manifest nhánh `gitops-demo` ở repo đó. Sửa nhầm bản trong repo app sẽ không thay đổi cụm.
- **Cuối ngày 2.** Nếu mock LLM chưa sinh tám bước, cài bộ trả lời cố định cho bài kiểm thử tích hợp trong môi trường test, đi qua luồng lưu thật. Đánh dấu dữ liệu mô phỏng rõ ràng. Nếu chưa có quyền S3 thì thử khôi phục từ bản sao lưu ngoài máy và ghi rõ S3 chưa nghiệm thu.
- **Cuối ngày 4.** Nếu hai Pod không đủ RAM khi cập nhật, giữ cơ chế đợi việc cũ và dùng Recreate. Đo gián đoạn và ghi RollingUpdate chưa đạt. Nếu AWS bị khóa, dùng K3s local cho lượt mới và trích riêng log AWS cũ. Không kết hợp số liệu từ hai môi trường thành một kết quả.
- **Ngày 5–7.** Tránh khởi động cả workflow dài khi thuyết trình. Lưu sẵn log, video ngắn, ảnh và snapshot dashboard trước khi hết phiên hoặc mất Pod. Không gửi thông báo tới kênh bên ngoài trong diễn tập nếu chưa có sự đồng ý.

<a id="bao-ve"></a>

## Kịch bản bảo vệ 7 phút đề xuất

Tải [slide HTML](../ops/submission/NT548-8D-Copilot-Slide.html) về máy và mở bằng trình duyệt. Bấm **F** để trình chiếu toàn màn hình, **←** và **→** để chuyển từng bước, **M** để chọn trang. Bấm vào ảnh giao diện hoặc Grafana để phóng to. Các liên kết đến GitHub cần quyền đọc repo.

| Thời gian | Slide | Thao tác và luận điểm |
|---|---|---|
| 0:00–0:45 | 1–2 | Đặt câu hỏi về báo cáo mà kỹ sư đang chờ. Giới thiệu ứng dụng kế thừa và phần DevOps nhóm thực hiện. |
| 0:45–1:35 | 3–4 | Chỉ đường đi từ commit qua CI đến Argo CD và K3s. Phân biệt ba job CI đã chạy với thiết kế triển khai Academy. |
| 1:35–3:00 | 5–7 | Giải thích vì sao phải so ID, trạng thái, tám bước và hash. Đối chiếu 10 yêu cầu được nhận, 10 bị chặn và ba lần thay Pod khi báo cáo đã hoàn tất. Còn thiếu ca đang phân tích. |
| 3:00–3:45 | 8 | Nêu điều kiện chặn F1-macro và lý do phải so mã mô hình trong cùng lượt build. Phân biệt bộ phân loại thật với LLM mô phỏng. |
| 3:45–4:45 | 9–10 | Mở ảnh Grafana, chỉ đường đi của cảnh báo nghiệp vụ. Đọc hai khoảng 16,5 và 6,5 giây từ hai mẫu probe khác nhau. Đây là lượt riêng với diễn tập hoàn tác. |
| 4:45–5:45 | 11–12 | Đọc trung vị p95 của ba lượt cho mỗi phiên bản. Tách các phép đo tải ổn định trên Compose khỏi 20/106 mẫu lỗi và 21,999 giây gián đoạn trên k3d. |
| 5:45–6:30 | 13 | Mô tả đường đi k3d → S3 → Docker. Kiểm 48 báo cáo, 384 bước và 108 sự kiện duyệt. Nêu giới hạn của lần sao lưu thủ công. |
| 6:30–7:00 | 14 | Chốt phần đã xác minh và các thử nghiệm EC2 còn thiếu. Mở [hồ sơ minh chứng](../ops/submission/evidence/README.md) khi cần đối chiếu. |

### Danh mục trước khi nộp

- [x] [Báo cáo Word](../ops/submission/NT548-8D-Copilot-Bao-cao.docx), [báo cáo HTML](../ops/submission/NT548-8D-Copilot-Bao-cao.html) và [slide HTML](../ops/submission/NT548-8D-Copilot-Slide.html) ghi đúng nhóm, tên giảng viên, ba thành viên, MSSV và đóng góp DevOps.
- [x] [Biên bản](../ops/VERIFICATION.md) phân biệt phiên bản đã đo, môi trường, các lượt lỗi và nguồn dẫn. PowerPoint và video cũ chỉ dùng để tham khảo lịch sử.
- [ ] Đối chiếu lại kết quả EC2 sau khi TV2 bàn giao. Nếu chưa chạy được, giữ nguyên giới hạn trên slide và trong báo cáo. Không dùng ngân sách phiên cũ làm chi phí đã xác nhận.
- [ ] Mở thử ngoại tuyến trên máy sẽ dùng để bảo vệ. Kiểm tra phông chữ, thao tác trình chiếu, ảnh, tệp minh chứng và quyền xem GitHub. Chỉ chia sẻ tệp đã lọc.
