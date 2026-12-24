# 8D Copilot với OpenAI trên máy cá nhân

Dùng Node.js 22.20.0 như trong .node-version. Cài các gói từ thư mục gốc và cho phép cài module SQLite của dự án.

    npm ci
    npm ci --prefix app/8D_hackathon_ui
    npm run demo:openai -- "D:/duong-dan-rieng/.env"

File riêng cần có OPENAI_API_KEY và OPENAI_MODEL. Nếu bỏ đường dẫn, chương trình đọc .env ở thư mục gốc. Giữ khóa ở backend, tránh đặt tên biến bắt đầu bằng VITE_. Không đưa file thật vào Git.

1. Đợi terminal hiện địa chỉ rồi mở [8D Reports](http://127.0.0.1:5558/#/8d). Trên Windows có thể thêm --open sau đường dẫn để tự mở trình duyệt.
2. Chọn một trong ba sự cố mẫu và bấm **Phân tích D1–D8**. Mỗi lần phân tích hoặc Re-analyze sử dụng API có tính phí. Chỉ dùng dữ liệu mẫu. Nếu gặp HTTP 429, đợi trước khi thử lại và kiểm tra hạn mức.
3. Đọc **Bản nháp AI** và **Case Overview**. Kỹ sư xử lý và phê duyệt riêng trong **8D Disciplines**. Mở lại báo cáo đã lưu không cần gọi lại mô hình.
4. Dừng bằng Ctrl+C trong terminal chạy demo. Dữ liệu SQLite và giao diện đã build nằm trong ops/.local/openai-demo, tách khỏi db.sqlite của dự án.

## Bản demo trên Lightsail

Nhóm dựng tạm một máy Lightsail trong tài khoản AWS cá nhân để trình bày ngày 25/12/2026. Máy này không thuộc quy trình GitOps và không dùng làm bằng chứng nghiệm thu. Máy chỉ mở cổng 443, dùng chứng chỉ Let's Encrypt và chặn API khi chưa đăng nhập. EventBridge Scheduler được đặt lịch xóa đúng máy này vào chiều 26/12/2026. Sau đó thu hồi khóa OpenAI của bản demo. Địa chỉ và thông tin đăng nhập được chia sẻ riêng, không ghi vào Git.

## Phạm vi của bản trên máy cá nhân

Đây là bản demo cục bộ dùng xác thực phát triển, chỉ lắng nghe trên 127.0.0.1. Không chuyển tiếp cổng ra Internet. Backend gửi mô tả sự cố, loại sự cố, ngày phát hiện, số lượng, thông tin vật tư và trạm làm việc tới OpenAI trong một yêu cầu. Luồng tạo nháp bỏ qua tìm kiếm tiền lệ, embedding và chẩn đoán độc lập. Các chức năng nâng cao như tạo lại từng bước sử dụng quy trình riêng và có thể vượt hạn mức. Kết quả của demo này không dùng làm bằng chứng nghiệm thu AWS Academy.
