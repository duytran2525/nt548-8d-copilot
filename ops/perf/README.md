# Đo tải và gián đoạn 8D Copilot

Chạy từ gốc worktree chứa bài đo bằng PowerShell 7. TV2 dựng app ở checkout riêng, bắt đầu với `865ea90`. Dùng cùng máy, đường mạng, k6, script và một báo cáo demo `Analyzed` đã xác minh cho cả hai bản. Ghi CPU, RAM, node, phiên bản k6 và đường mạng theo `SETUP_ID`. Chỉ dùng HTTP loopback có cổng (Compose là 8088) hoặc `http://frontend.eightd-demo.svc.cluster.local:8080` trong cụm thử. Tránh port-forward tới Pod có thể bị thay khi đo rollout.

## K1 · Ba lượt trước và ba lượt sau

```powershell
$script = 'ops/perf/eightd.js'
$dir = 'ops/.local/evidence/' + [DateTime]::UtcNow.ToString('yyyyMMddTHHmmssZ')
New-Item -ItemType Directory -Path $dir -ErrorAction Stop | Out-Null
$env:BASE_URL = 'http://127.0.0.1:8088'
$env:REPORT_ID = [guid]::Parse((Read-Host 'Demo report UUID')).ToString()
$env:SETUP_ID = Read-Host 'Machine and network identifier'
$env:SCRIPT_SHA = git log -1 --format=%H -- $script
$env:APP_SHA = Read-Host 'Full Git SHA of the running application'
$env:EIGHTD_EXPECTED_MODEL_VERSION = ''
$phase = 'before'
```

Thử ca âm một lần với `k6 run -e MODE=warmup -e NEGATIVE_TEST=true $script`. Xác nhận lỗi do ngưỡng GET `p(95)<0` và mã thoát khác 0. Cờ này chỉ áp dụng cho lệnh đó.

Chạy khối dưới ở mỗi phiên bản. Trước lần thứ hai, giữ nguyên `$dir`, đổi `$phase = 'after'`, cập nhật `$env:APP_SHA` và đặt `$env:EIGHTD_EXPECTED_MODEL_VERSION` bằng 16 ký tự hex từ artifact của bản mới. Bản gốc cũng có thể đặt mã nếu đã biết.

```powershell
foreach ($n in 1..3) {
    $out = "$dir/$phase-$n.json"
    if (Test-Path $out) { throw "Đã có $out" }
    k6 run -e MODE=warmup $script
    if ($LASTEXITCODE -ne 0) { throw 'Kiểm tra làm nóng, báo cáo mẫu và model' }
    k6 run -e MODE=steady -e "OUT=$out" $script
    if ($LASTEXITCODE -ne 0) { Write-Warning "Kiểm tra log và giữ lại $out" }
}
```

Mỗi lượt làm nóng 30 giây, đo riêng 120 giây, timeout 5 giây. Mục tiêu 960 GET và 240 POST, p95 tương ứng dưới 500 và 1.000 ms, lỗi HTTP dưới 1%, không bỏ lượt, không có 200 sai nội dung. Mỗi POST phải trả nhóm `assembly` và phiên bản hợp lệ.

```powershell
python ops/perf/compare.py --before "$dir/before-1.json" "$dir/before-2.json" "$dir/before-3.json" --after "$dir/after-1.json" "$dir/after-2.json" "$dir/after-3.json"
```

JSON ghi p95 từng lượt, tỷ lệ lỗi, số yêu cầu, lượt bỏ, RPS theo thời gian thực và trung vị ba p95 mỗi API. `changePercent` dương nghĩa là chậm hơn, bằng `null` nếu mốc gốc bằng 0. Thiếu lượt đồng điều kiện thì chỉ công bố từng lượt.

## K2 · Hai lần đo riêng khi cập nhật và rollback

Đặt `APP_SHA` theo bản đang phục vụ lúc bắt đầu. Chọn tên mới cho mỗi lần. Khởi động trước khi cập nhật, giữ đủ thời gian sau phục hồi. Mặc định 600 giây, có thể đặt `CONTINUITY_SECONDS` từ 3 đến 3600. Trong cửa sổ khác TV2 thực hiện kịch bản triển khai và ghi mốc UTC.

```powershell
$run = "$dir/rollout"  # Đổi thành "$dir/rollback" cho lần thử lỗi
if ((Test-Path "$run.json") -or (Test-Path "$run.jsonl")) { throw 'Đổi tên lượt đo' }
k6 run --log-format=raw --console-output="$run.jsonl" -e MODE=continuity -e "OUT=$run.json" $script
python ops/perf/compare.py --continuity "$run.json" "$run.jsonl"
```

Mỗi giây chỉ đọc báo cáo một lần. Giữ cả JSON tổng kết và các dòng `startedAt` (UTC), `reportId`, `status`, `timeout`, `contentOk`. Tệp mẫu được sắp theo giờ gửi khi đọc. Khoảng cách ngoài 0,5–1,5 giây bị từ chối. Phân tích đếm chuỗi lỗi liên tiếp dài nhất và thời gian từ lỗi đầu tới lần phục hồi cuối cùng, tức mẫu tốt đầu tiên của chuỗi ít nhất ba mẫu tốt không còn lỗi nào phía sau. `serverErrorSeconds` tính cùng mốc kết thúc nhưng bắt đầu từ phản hồi 5xx đầu tiên, nên không gồm lỗi kết nối xảy ra trước đó. Không thấy lỗi ở độ phân giải 1 giây hoặc chưa xác nhận phục hồi thì `disruptionSeconds` là `null`. Dùng thêm `--revert-start` và `--revert-end` với hai mốc ISO 8601 đuôi `Z` từ log để tính riêng `revertSeconds`.

Mã thoát của `compare.py` là 0 khi đạt ngưỡng hoặc ổn định cuối chuỗi, 1 khi vượt ngưỡng hoặc chưa ổn định, 2 khi dữ liệu không đủ tin cậy hoặc sai đối số. Khi diễn tập 503, kiểm tra thêm `failedSamples` và log triển khai.

## Kiểm thử và O2

```powershell
node --test ops/perf/eightd.test.mjs
python -m unittest discover -s ops/tests -p test_perf.py
promtool check rules ops/k8s/observability/rules.yml
promtool test rules ops/tests/alerts/cases.yml
```

Hai lệnh đầu dùng dữ liệu giả lập. TV2 hoặc CI chạy promtool, nạp `rules.yml` qua `rule_files`, giữ scrape và evaluation mỗi 5 giây. Thử riêng lỗi API 45 giây khi health xanh. Lưu UTC mẫu lỗi đầu, mẫu tốt đầu và hai thông báo firing/resolved của receiver để đối chiếu mục tiêu 30/60 giây.
