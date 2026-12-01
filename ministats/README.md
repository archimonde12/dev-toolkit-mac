# MiniStats

Hiển thị CPU và RAM trên thanh menu macOS, kiểu Stats nhưng tối giản. Khoảng 550 dòng Swift, không dùng thư viện ngoài.

Thanh menu hiện 2 dòng nhỏ xếp chồng (rộng ~49pt): `CPU 11%` trên, `RAM 82%` dưới. Số chuyển **đỏ** khi ≥ 90%. Bấm vào để xem bảng điều khiển:
- **Thẻ CPU**: % lớn, biểu đồ 2 phút gần nhất, thanh chia người dùng / hệ thống
- **Thẻ RAM**: % lớn, đã dùng / tổng, thanh nhiều màu App · Wired · Nén · Cache kèm chú thích. Cách tính giống Activity Monitor: đã dùng = App + Wired + Nén.
- Mức tải: từ 70% hiện nhãn **Cao** cạnh tiêu đề thẻ; từ 90% nhãn **Quá tải** và số chuyển đỏ. Theo chế độ sáng/tối của macOS.
- Mở Activity Monitor · Mở cùng macOS · Thoát

Số liệu cập nhật mỗi 2 giây. Bản thân app dùng khoảng 0% CPU và 40 MB RAM.

## Build & cài (offline)

```bash
cd ~/Projects/archi-ai-labs/dev-toolkit-mac/ministats
./build.sh            # test + build + ký + kiểm tra bảo mật
./build.sh install    # + cài vào ~/Applications và mở
```

## An toàn

- **App Sandbox bật, không có quyền mạng**, nên kernel chặn mọi kết nối. Tự kiểm tra bằng `./verify.sh ~/Applications/MiniStats.app`.
- Không cần quyền gì: không cần Trợ năng, Ghi màn hình hay Full Disk Access.
- Chỉ **đọc** thống kê CPU và RAM của kernel (`host_statistics`), không đọc file, không ghi gì ra đĩa.
- Kiểm tra nhanh trong sandbox: `~/Applications/MiniStats.app/Contents/MacOS/MiniStats --print`

## Cấu trúc

```
Sources/Core/Stats.swift   đọc CPU/RAM + tính % (thuần, có test)
Sources/Core/Trend.swift   mức tải, lịch sử CPU, tỉ lệ thanh RAM (có test)
Sources/App/               AppDelegate (thanh menu) · DashboardView (thẻ CPU/RAM) · main
Tests/main.swift           25 kiểm tra, chạy trong build.sh
```
