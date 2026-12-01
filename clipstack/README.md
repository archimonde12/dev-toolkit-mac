# ClipStack

Trình quản lý clipboard dạng **ngăn xếp** cho macOS, kiểu Jumpcut, viết mới hoàn toàn (không lấy code của Jumpcut hay của dự án mã nguồn mở nào). Có thêm **dịch nhanh Anh → Việt** kiểu DeepL. Khoảng 1.500 dòng Swift (kể cả comment), tự đọc hết được.

## Cách dùng

| Thao tác | Kết quả |
|---|---|
| Copy (⌘C) như bình thường | Mỗi lần copy text được đẩy lên đầu stack (tối đa 40 mục) |
| Giữ **⌘⇧** rồi nhấn **V** | Hiện bảng (bezel) với mục mới nhất |
| Vẫn giữ ⌘⇧, nhấn **V** tiếp | Lùi dần về các mục cũ hơn (↑ để quay lại) |
| **Thả** ⌘⇧ | Dán mục đang chọn vào app đang gõ |
| Nhấn ⌘⇧V rồi thả ngay | Bảng ở lại: V/↓/↑ để chọn, 1–9 chọn nhanh, ↩ dán, ⌫ xoá mục, ⎋ huỷ |
| Bấm icon 📋 trên thanh menu | Thẻ đầu menu (số mục / sức chứa, trạng thái ghi). 9 mục gần nhất có icon theo loại (liên kết, email, số, mã màu, code, đoạn văn) và dòng phụ ghi loại · số dòng · số ký tự; bấm hoặc gõ 1–9 để dán. Mục cũ hơn nằm trong **Cũ hơn ›**, công tắc nằm trong **Cài đặt ›** |

Nếu chưa cấp quyền Trợ năng, khi chọn một mục app chỉ **chép** mục đó vào clipboard, bạn tự bấm ⌘V để dán.

### Dịch nhanh Anh → Việt

| Thao tác | Kết quả |
|---|---|
| Bôi đen text ở bất kỳ app nào, bấm **⌃⇧T hai lần** (Control + Shift + T) (trong nửa giây) rồi thả phím | Cửa sổ nhỏ hiện bản dịch cạnh con trỏ chuột |
| ↩ hoặc ⌘C trong cửa sổ | Chép bản dịch (đồng thời đẩy vào stack) |
| ⎋ hoặc bấm ra ngoài | Đóng |

Cách lấy text giống DeepL: app gửi ⌘C, lấy text vừa copy, rồi **trả lại clipboard cũ** của bạn. Cả lần copy lẫn lần trả lại đều không được ghi vào stack. Tính năng này cần quyền Trợ năng (xem bên dưới).

Chọn nguồn dịch trong menu › **Dịch bằng … ›**:
- **Apple — offline** (mặc định): dịch ngay trên máy bằng framework Translation của macOS. Text **không rời máy**. Gói Anh–Việt đã được cài sẵn.
- **Claude Haiku**: dịch hay hơn, hiểu ngữ cảnh, nhưng **text bôi đen được gửi lên Anthropic**. Bấm *Nhập API key Claude…* rồi dán key (⌘V dùng được). Key cất trong Keychain. Nếu key nằm trong lịch sử clipboard, app tự xoá nó khỏi stack và khỏi clipboard. Cửa sổ kết quả luôn ghi rõ nguồn nào đã dịch.

Phím tắt dùng ⌃⇧T (không dùng ⌘⇧T) để không đè lên “mở lại tab vừa đóng” của trình duyệt.

## Build & cài (offline)

Cần Xcode (đã có sẵn trên máy). Không tải package nào.

```bash
cd ~/Projects/archi-ai-labs/dev-toolkit-mac/clipstack
./make-cert.sh        # một lần: tạo chứng chỉ ký riêng trong Keychain (xem bên dưới)
./build.sh            # test + build + ký + kiểm tra bảo mật → build/ClipStack.app
./build.sh install    # như trên + cài vào ~/Applications rồi mở
```

Muốn tự chạy khi đăng nhập: menu › Cài đặt › **Mở cùng macOS**.

### Bật tự dán (tuỳ chọn)

Tự dán = thả ⌘⇧ là dán luôn, không cần bấm ⌘V. Cách bật:

1. *Cài đặt hệ thống › Quyền riêng tư & Bảo mật › Trợ năng*: nếu đã có dòng ClipStack cũ, chọn nó rồi bấm **−** để xoá.
2. Bấm **+** → chọn `~/Applications/ClipStack.app` → bật công tắc.
3. Thoát ClipStack (menu › Thoát) rồi mở lại: macOS chỉ báo quyền mới cho app khi nó khởi động lại. Mở menu, cảnh báo “Cần quyền Trợ năng để tự dán” biến mất là xong.

**Chữ ký cố định.** `./make-cert.sh` tạo một chứng chỉ ký tự cấp “dev-toolkit-mac local signing” trong Keychain đăng nhập (offline, khoá riêng chỉ nằm trong Keychain, chỉ `codesign` được dùng). `build.sh` ký bằng chứng chỉ này, nên macOS nhận ra mọi bản build là **cùng một app** và quyền Trợ năng không mất khi build lại. Nếu chưa có chứng chỉ, `build.sh` quay về ký ad-hoc. Khi đó mỗi lần build lại phải làm lại bước 1–2. Keychain Access báo chứng chỉ “không tin cậy”: điều này bình thường với chứng chỉ tự cấp và không ảnh hưởng tới việc ký.

Khi đổi cách ký (ad-hoc ↔ chứng chỉ), nếu đã lưu API key, lần dùng Claude Haiku đầu tiên macOS có thể hỏi mật khẩu đăng nhập để cho app đọc Keychain: chọn **Luôn cho phép**.

Kiểm tra nhanh trong sandbox (dịch Apple, XPC, Keychain; không dùng mạng): `~/Applications/ClipStack.app/Contents/MacOS/ClipStack --selftest`

## An toàn: app làm gì và không làm gì

| Cam kết | Cơ chế | Tự kiểm chứng |
|---|---|---|
| **Process giữ clipboard không có mạng** | `ClipStack.app` chạy App Sandbox, **không** có entitlement mạng, nên kernel từ chối mọi `connect()`. Lịch sử clipboard không thể bị gửi đi | `./verify.sh ~/Applications/ClipStack.app` |
| Mạng chỉ nằm trong 1 process nhỏ | `HaikuService.xpc` (gói bên trong app) là process duy nhất có quyền mạng, và chỉ kết nối **ra** (`network.client`). Nó chỉ nhận đúng đoạn text cần dịch cùng API key, không đụng clipboard, không cache, không cookie. Chỉ được gọi khi bạn chọn Claude Haiku | `verify.sh` kiểm tra entitlement và việc không link AppKit |
| Chỉ gọi `api.anthropic.com` | Địa chỉ duy nhất trong code service. Đây là **thuộc tính của code**: sandbox macOS không giới hạn được theo tên miền | `verify.sh` quét chuỗi URL trong binary |
| Không thư viện ngoài | Chỉ dùng framework của Apple (AppKit, Carbon, Translation, Security…) | `verify.sh` kiểm tra bằng `otool -L` |
| Không đọc file của bạn | Sandbox không có entitlement truy cập file, app chỉ thấy `~/Library/Containers/local.clipstack` | `verify.sh` báo nếu có entitlement lạ |
| **Lịch sử chỉ nằm trong RAM** | Không ghi ra đĩa. Thoát app thì mất. Mặc định tự xoá khi khoá máy, ngủ hoặc chuyển user | Đĩa chỉ lưu vài công tắc (UserDefaults) và API key (Keychain) |
| Bỏ qua mật khẩu | Clip có marker `org.nspasteboard.ConcealedType` / `TransientType` không bao giờ được lưu. Các app mật khẩu tử tế (1Password, KeePassXC…) có gắn marker này khi copy mật khẩu | test `password-manager clip skipped` |
| Không phải keylogger | Phím tắt dùng Carbon `RegisterEventHotKey`, chỉ nhận đúng 2 tổ hợp ⌘⇧V và ⌃⇧T. Không cần quyền *Input Monitoring* | Không có trong danh sách Input Monitoring |
| Chỉ text | Ảnh và file không được ghi lại. Clip trên 256 KB bị bỏ qua | test `non-text clip ignored` |

Đã kiểm chứng bằng spike: app sandbox cấu hình như `ClipStack.app` gọi `connect()` tới `127.0.0.1` thì nhận `Operation not permitted`, còn XPC service có `network.client` thì kết nối được.

## Giới hạn cần biết

- App mật khẩu **không** gắn marker, hoặc bạn copy mật khẩu/private key từ file text, thì clip đó **vẫn bị ghi** vào stack (trong RAM). Khi đó bật **Tạm dừng ghi** trước khi copy, hoặc **Xoá toàn bộ lịch sử** sau khi dán.
- Chuỗi Swift không xoá trắng được bộ nhớ 100%. Dữ liệu cũ có thể còn trong RAM đến khi bị ghi đè, nhưng không bao giờ được lưu ra đĩa (ngoại trừ swap của hệ thống).
- Phím tắt **⌘⇧V**, giống Jumpcut trên máy này. Nó đè lên ⌘⇧V riêng của từng app (ví dụ “dán không định dạng” trong Chrome/Slack), giống hệt lúc dùng Jumpcut. Muốn đổi thì sửa enum `Shortcut` đầu file `Sources/App/AppDelegate.swift` rồi build lại.
- Như Jumpcut (tắt wraparound): nhấn V tới mục cũ nhất thì dừng, không quay vòng về đầu.
- Nếu app khác đã chiếm ⌘⇧V, menu sẽ hiện cảnh báo, và bạn vẫn dùng được qua menu.

## Cấu trúc

```
Sources/Core/          ClipStore (stack trong RAM) · ClipFilter (bỏ qua mật khẩu) · ClipFormat · ClipKind (đoán loại clip) · PasteboardWatcher
Sources/App/           AppDelegate · ClipMenu (dựng menu + thẻ đầu) · BezelController (bảng ⌘⇧V) · HotKey (Carbon) · Paster (⌘V/⌘C)
                       SelectionGrabber (lấy text bôi đen) · Translators (Apple, Haiku client, Keychain) · TranslatePanel
Sources/Shared/        giao thức XPC giữa app và service
Sources/Net/           HaikuAPI (dựng request / đọc phản hồi) — chỉ có trong service
Sources/HaikuService/  XPC service, process duy nhất có mạng
Tests/main.swift       84 kiểm tra, chạy tự động trong build.sh (pasteboard riêng, JSON mẫu, không gọi mạng)
Resources/             Info.plist · ClipStack.entitlements (chỉ sandbox) · HaikuService-* (sandbox + network.client)
build.sh · verify.sh
```
