# dev-toolkit-mac

*🇬🇧 [English](README.md) · 🇻🇳 Tiếng Việt*

**Dev Tools** là một app thanh menu macOS gom các việc vặt hằng ngày của dân lập trình:

- **Icon thanh menu:** xem nhanh CPU, RAM và hạn mức Claude; chuột phải để mở bảng điều khiển.
- **Trang công cụ** (⌃⌥T): JSON, timestamp, mã hoá/giải mã (Base64, URL, JWT), sinh dữ liệu, cổng đang mở, thông tin máy, bảng lệnh ⌘K và két cục bộ.
- **Kho bộ nhớ tạm** (⌘⇧V): giữ ⌘⇧ rồi bấm V để lùi về những gì đã chép, thả tay để dán.
- **Bảng vùng chọn** (⌃⇧T T): bôi đen chữ ở bất kỳ đâu rồi dịch (Apple Translation chạy offline, hoặc Claude Haiku) hay giải mã.
- **Tab NOW:** các bảng NOW, phiên Claude đang mở, hạn mức Claude, Cursor và Antigravity, lấy từ server NOW chạy trên máy trong [`now/`](now/README.vi.md).
- **Widget màn hình nền** hiện CPU và RAM.

Mọi thứ được build từ mã nguồn trên máy bạn. Không có bản dựng sẵn để tải.

## Yêu cầu

| | |
|---|---|
| Máy | Mac Apple Silicon (arm64) |
| macOS | 26 trở lên (bộ dịch dùng framework Translation) |
| Xcode | Xcode đầy đủ, không chỉ Command Line Tools: bản build gọi `xcodebuild` và `appintentsmetadataprocessor`. Mở Xcode một lần để đồng ý giấy phép. |
| Node.js | 18.10 trở lên, cho server NOW. Cài bằng nvm hay Homebrew đều được. |
| Python 3 | Bản đi kèm Xcode là đủ. |

## Cài đặt

1. Clone repo vào chỗ sẽ để lâu dài. Server NOW chạy thẳng từ thư mục này, nên dời hay xoá nó thì tab NOW hỏng cho tới khi build lại.

   ```bash
   git clone https://github.com/archi-ai-labs/dev-toolkit-mac.git ~/Projects/dev-toolkit-mac
   ```

2. Không bắt buộc nhưng nên làm: tạo chứng chỉ ký cục bộ, một lần duy nhất. Không có nó, mỗi lần build lại macOS sẽ quên quyền Trợ năng (cần cho tự dán).

   ```bash
   ~/Projects/dev-toolkit-mac/devtools/macos/make-cert.sh
   ```

   Script chạy offline, chỉ thêm một chứng chỉ tự ký tên "dev-toolkit-mac local signing" vào keychain đăng nhập.

3. Build và cài:

   ```bash
   ~/Projects/dev-toolkit-mac/devtools/macos/build.sh
   ```

   Script chạy unit test, build `~/Applications/Dev Tools.app` kèm widget, cài server NOW thành LaunchAgent (`io.github.archi-ai-labs.now-dash`, cổng 4400), rồi mở app. Icon hiện trên thanh menu.

   Muốn NOW chạy cổng khác thì gõ `NOW_PORT=4500 ./build.sh`.

## Lần chạy đầu

- **Mở app:** ⌃⌥T, hoặc bấm icon trên thanh menu.
- **Tự dán** từ kho bộ nhớ tạm cần quyền Trợ năng. Cấp khi app hỏi, hoặc vào Cài đặt hệ thống › Quyền riêng tư & Bảo mật › Trợ năng.
- **Dịch bằng Claude Haiku** cần API key Anthropic của bạn. Nhập ở Dev Tools › Kho › Cài đặt; key được cất trong Keychain của macOS, không bao giờ nằm trong file. Chỉ đoạn chữ bạn bôi đen được gửi lên Anthropic. Bộ dịch Apple Translation chạy offline, không cần key.
- **Mở cùng macOS:** chuột phải icon thanh menu, bật "Mở cùng macOS".
- **Ngôn ngữ:** mặc định tiếng Anh; đổi sang tiếng Việt bằng nút ngôn ngữ trong bảng.

## Phím tắt

| Phím | Tác dụng |
|---|---|
| ⌃⌥T | Mở Dev Tools |
| ⌘K | Bảng lệnh (trong Dev Tools) |
| ⌘⇧V | Kho bộ nhớ tạm: giữ ⌘⇧, bấm V để lùi, thả tay để dán |
| ⌃⇧T T | Dịch hoặc giải mã đoạn chữ đang bôi đen |

## Cập nhật

```bash
cd ~/Projects/dev-toolkit-mac && git pull && devtools/macos/build.sh
```

Chạy lại `build.sh` sau mỗi lần sửa mã Swift, `devtools/index.html` hay `now/public/styles.css`. Server NOW đọc file của nó trực tiếp; chỉ cần khởi động lại khi sửa `now/src`:

```bash
launchctl kickstart -k gui/$(id -u)/io.github.archi-ai-labs.now-dash
```

## Gỡ cài đặt

```bash
pkill -x DevTools; rm -rf ~/Applications/"Dev Tools.app"
```

```bash
launchctl bootout gui/$(id -u)/io.github.archi-ai-labs.now-dash; rm -f ~/Library/LaunchAgents/io.github.archi-ai-labs.now-dash.plist
```

Nếu đã tạo chứng chỉ ký, xoá "dev-toolkit-mac local signing" trong Keychain Access › login. API key là mục "local.clipstack" trong cùng keychain.

## Gỡ rối

- **Không tìm thấy `xcodebuild` hay `appintentsmetadataprocessor`:** cài Xcode đầy đủ, rồi chạy `sudo xcode-select -s /Applications/Xcode.app`.
- **Build dừng ở bước test:** có test hỏng, output ghi rõ ca nào. App đang cài chưa bị đụng tới.
- **Tab NOW trống:** kiểm tra server bằng `curl -s localhost:4400 >/dev/null && echo up`. Server không chạy thì gõ `now/bin/install-service`; script này tự tìm Node của nvm.
- **Tự dán ngừng chạy sau khi build lại:** bạn đang build không có chứng chỉ ký. Chạy `make-cert.sh`, build lại, rồi cấp quyền Trợ năng lần cuối.

## Cấu trúc repo

| Thư mục | Là gì |
|---|---|
| [`devtools/`](devtools/) | App Dev Tools: `index.html` (trang công cụ) và `macos/` (mã Swift, `build.sh`) |
| [`now/`](now/README.vi.md) | NOW: server Node cục bộ cho tab NOW và plugin Claude Code `/now` |
| [`ministats/`](ministats/README.md) | App CPU/RAM chạy riêng, nay đã gộp vào Dev Tools |
| `design-review/` | Bản thử thiết kế và ảnh chụp màn hình |
