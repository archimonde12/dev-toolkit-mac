# Liquid Glass bản 27 cho popover Dev Tools: nghiên cứu

Ngày 09/12/2026 · máy chạy macOS 27.2.1, SDK 27.2 · chỉ nghiên cứu, chưa sửa code.
Trang duyệt từng đề xuất: [2026-12-09-liquid-glass-27.html](2026-12-09-liquid-glass-27.html).

Ghi chú phạm vi: app là app menu bar **macOS**, không phải iOS. "iOS 27.2" được hiểu là ngôn ngữ thiết kế chung của bản 27 (iOS 27, macOS 27 Golden Gate). Không tìm thấy thay đổi nào riêng cho 27.2: các ghi chú bản 27.0.1, 27.2, 27.2.1 không nhắc Liquid Glass (theo liquidglassdesign.com, chưa tự đối chiếu với trang của Apple).

## 1. Kết luận ngắn

1. **Kính thật phải do macOS vẽ, không vẽ được trong web.** `backdrop-filter` trong WKWebView chỉ làm mờ nội dung web phía sau, không bao giờ thấy desktop sau popover. Khúc xạ kiểu Liquid Glass trên web cần SVG `feDisplacementMap` trong `backdrop-filter`, mà theo các bài viết về Liquid Glass trên web thì chỉ Chromium vẽ được (chưa tự thử khúc xạ trên 27.2; `CSS.supports` của WebKit trả true, nhưng đó chỉ là nhận cú pháp). Đường đúng: để WKWebView trong suốt, cho kính của popover (hoặc `NSGlassEffectView`) hiện qua ở cột điều hướng.
2. **Apple chỉ cho kính ở lớp điều khiển và điều hướng, không cho lớp nội dung** (HIG Materials). Với popover này: rail và cột trang con được; thẻ, bảng, hero thì giữ nền đặc. Popover và sidebar dùng biến thể **regular** (nhiều chữ), không dùng **clear**.
3. **Kính vẽ trong web (dropdown, bong bóng, ⌘K, toast) gần như phải đặc** để giữ tương phản chữ ≥ 4.5:1: lớp nền phải đục ≥ 85% ở chế độ sáng và ≥ 93% ở chế độ tối, vì chữ phụ (`--mute`) là thứ trượt trước. Hiệu ứng nhìn thấy chủ yếu đến từ viền sáng trên, viền tối quanh mép (kiểu bản 27) và độ mờ nhẹ, không phải độ trong.
4. **Chuyển động: giữ bộ token hiện có.** Spring mặc định của Apple (0,5 s) là cho chạm tay, chậm với một công cụ dev bấm cả ngày. HIG Motion còn dặn tránh thêm chuyển động cho thao tác lặp nhiều. Chỉ nên thêm một token spring dạng `linear()` nếu muốn, không đổi tính cách.
5. **Rủi ro lớn nhất là chưa nhìn tận mắt.** Bản thử native đã dựng (mục 5) nhưng macOS không cho chụp cửa sổ, nên chưa xác nhận được kính có hiện qua web view trong popover hay không.

## 2. Bản 27 thay đổi gì ở vật liệu

| Thay đổi | Nguồn | Mức tin |
|---|---|---|
| Thanh trượt trong suốt (từ rất trong tới gần đục) thay cho công tắc Clear/Tinted; điểm giữa là mặc định | MacRumors, iGeeksBlog, liquidglassdesign.com | Báo chí, nhiều nguồn khớp |
| Mép kính có viền tối, ánh sáng mép (specular) sáng hơn, khuếch tán nội dung phức tạp tốt hơn | MacRumors (tiêu đề bài 10/06), iDrop News | Báo chí |
| Khúc xạ đều hơn, thêm độ sâu cho menu và nút | iDrop News, Yarygin | Báo chí |
| macOS 27: bo góc cửa sổ chặt hơn Tahoe và thống nhất giữa các app, sidebar tràn mép không nổi, bóng cửa sổ mới, cửa sổ đang dùng dễ nhận hơn | iDrop News, liquidglassdesign.com | Báo chí |
| Ánh sáng mép theo con quay hồi chuyển có vẻ đã bỏ, cố định ở trên và dưới | liquidglassdesign.com (quan sát bản beta) | Yếu |
| App đã dùng Liquid Glass tự nhận thay đổi mà không cần build lại | iDrop News, liquidglassdesign.com | Báo chí |
| Figma kit: frost 6, refraction 0.7, depth 30 | liquidglassdesign.com tự đọc từ kit | **Không phải số Apple công bố** |

Apple không công bố thông số số học cho vật liệu. Trang HIG Materials và Motion lần sửa cuối là 09/09/2025, chưa có mục riêng cho bản 27.

## 3. API mới trong SDK 27.2 (đọc thẳng header, nguồn gốc)

| API | Có từ | Dùng được cho app này không |
|---|---|---|
| `NSGlassEffectView` (`style` regular/clear, `tintColor`, `cornerRadius`, `contentView`) | macOS 26 | Có. Đặt dưới web view ở cột điều hướng |
| `NSGlassEffectView.effectIsInteractive`: kính phản hồi khi tương tác, nên bật cho kính làm nền điều khiển | **macOS 27** | Chỉ phản hồi sự kiện native; nút trong web không kích hoạt được. Cần `#available(macOS 27, *)` |
| `NSGlassEffectContainerView.spacing`: gộp các mảng kính gần nhau, vẽ một lượt | macOS 26 | Chỉ khi có nhiều mảng kính native |
| `NSView.cornerConfiguration`, `effectiveCornerRadii`, `NSViewCornerRadius`/`Radii`: góc vuông, capsule, **concentric** | **macOS 27** | Cho view native. Trong web phải tự tính: bo trong = bo ngoài − khoảng đệm |
| `NSStatusItem.expandedInterfaceDelegate` + `NSStatusItemExpandedInterfaceSession`: hệ thống quản lý vòng đời giao diện mở ra dưới biểu tượng menu bar | **macOS 27** | Có thể thay `NSPopover` bằng cửa sổ riêng do hệ thống theo dõi. Việc lớn, để sau |
| `NSSegmentedControl.role` / `NSToolbarItemGroup.role` (tabs, chọn giá trị) | **macOS 27** | Không: tab của app vẽ bằng web |
| `NSMenuItem.preferredImageVisibility` | **macOS 27** | Menu chuột phải của biểu tượng menu bar, nếu muốn hiện icon |

App build với `-target arm64-apple-macos26.0` (`macos/build.sh:12`), nên mọi API 27 phải bọc `#available`.

## 4. Chuyển động: số liệu gốc và áp dụng

Từ `SwiftUICore.swiftinterface` (SDK 27.2), định nghĩa nguyên văn:

| Preset | Thời lượng | Độ nảy |
|---|---|---|
| `.smooth` | 0,5 s | 0 |
| `.snappy` | 0,5 s | 0,15 |
| `.bouncy` | 0,5 s | 0,3 |
| `.spring` (mặc định) | 0,5 s | 0 (bản `response 0.5, dampingFraction 0.825` là overload bị đánh dấu disfavored, không phải mặc định) |
| `.interactiveSpring` | 0,15 s | 0,15 |

Đây là preset chung của SwiftUI, **không phải thông số riêng cho chuyển động của kính**. Apple chưa công bố số cho kiểu kính "materialize", hợp khối (`glassEffectID`, `GlassEffectTransition.matchedGeometry`) hay phản hồi khi nhấn. HIG Motion chỉ nói kính phản hồi chạm tay mạnh hơn, **trackpad nhẹ hơn**: máy Mac dùng trackpad nên phản hồi phải kín đáo.

Áp vào app (SaaS, tính cách precise, đã chốt ở khảo sát 08/12):

- Mở/đóng popover: giữ `popover.animates = true`. Hệ thống tự vẽ, tự theo Reduce Motion.
- Dropdown, bong bóng, ⌘K: giữ 0,2 s vào, 0,1 s ra, không nảy.
- Thanh chỉ tab, công tắc: nếu muốn "cảm giác spring" thì dùng spring precise của dm-web (0,2 s, nảy 0), quy ra CSS:
  ```css
  --spring-snappy: linear(0, 0.068, 0.209, 0.363, 0.506, 0.626, 0.722, 0.796, 0.852, 0.894, 0.925,
    0.947, 0.962, 0.974, 0.982, 0.987, 0.991, 0.994, 0.996, 0.997, 1); /* dùng với 270ms */
  ```
  Đường này **không** giống `cubic-bezier(.05,.7,.1,1)` đang dùng: bezier đã đi 62% ở 20 ms và 95% ở 100 ms, spring mới 13% và 82%. Bezier hiện tại cho cảm giác bật nhanh hơn, hợp tính cách precise hơn. Không đề xuất đổi.
- Không dùng `.snappy`/`.bouncy` của Apple (có nảy) và không dùng thời lượng 0,5 s.

## 5. Bản thử native (chưa xem được hình)

[2026-12-09-glass-spike.swift](2026-12-09-glass-spike.swift) (bản chép của mã thử): một `NSPopover` chứa WKWebView trong suốt (`drawsBackground = false`, `body` nền trong suốt), nền sau là sọc màu. Bản A dùng nền của chính popover, bản B bọc web view trong `NSGlassEffectView`.

Đã xác nhận (chạy trong WKWebView trên 27.2):

- `prefers-reduced-motion`, `prefers-contrast`, `prefers-color-scheme` chạy đúng. **`prefers-reduced-transparency` thì không**: WKWebView nhận cú pháp nhưng trả `false` cho cả `reduce` lẫn `no-preference`. Vì vậy app tự đọc Reduce Transparency và Increase Contrast của macOS rồi bật/tắt class `glass`, không dùng media query (sửa ngày 09/12 sau khi kính không hiện).
- `linear()` easing: có. `backdrop-filter: blur()`: có.
- `corner-shape: squircle`: **không**. Góc "squircle" kiểu Apple không vẽ được bằng CSS trong WebKit này.

Chưa xác nhận: kính có hiện qua phần web trong suốt hay không, và trông thế nào. `screencapture` bị từ chối (thiếu quyền ghi màn hình), công cụ chụp cửa sổ không nhận được hình. Cách tự xem:

```bash
open -n /private/tmp/claude-502/s/686621540255/scratchpad/glass/GlassSpikeA.app --args A x hold
```

```bash
open -n /private/tmp/claude-502/s/686621540255/scratchpad/glass/GlassSpikeB.app --args B x hold
```

Hai cửa sổ chồng cùng một chỗ: mở từng cái. App thử không có menu nên ⌘Q không thoát được; đóng bằng lệnh dưới. Thư mục scratchpad có thể bị xoá khi khởi động lại máy; khi đó build lại từ file .swift ở trên.

```bash
pkill -f GlassSpike
```

## 6. Còn mở

- Chưa đo tương phản chữ của rail và cột trang con trên kính native: phụ thuộc hình nền desktop và thanh trượt trong suốt của người dùng. Chỉ đo được khi nhìn bản thử.
- Không biết bán kính bo của popover trên 27.2, nên chưa tính được bo concentric cho thẻ bên trong.
- Thanh trượt trong suốt của macOS có thể chỉ tác động icon chứ không phải toàn hệ thống: hai nguồn nói ngược nhau.

## Nguồn

- Apple HIG [Materials](https://developer.apple.com/design/human-interface-guidelines/materials), [Motion](https://developer.apple.com/design/human-interface-guidelines/motion) (đọc qua bản JSON của trang)
- SDK 27.2: `AppKit.framework/Headers/NSGlassEffectView.h`, `NSStatusItem.h`, `NSView.h`, `NSSegmentedControl.h`; `SwiftUICore.swiftinterface`
- [MacRumors: Liquid Glass](https://www.macrumors.com/guide/liquid-glass/), [MacRumors: chỉnh độ trong iOS 27](https://www.macrumors.com/how-to/ios-27-tone-down-liquid-glass-transparency/)
- [iDrop News: iOS 27 và macOS Golden Gate sửa Liquid Glass](https://www.idropnews.com/news/apple-fixes-liquid-glass-ios-27-macos-golden-gate/265049/)
- [liquidglassdesign.com: thay đổi Liquid Glass bản 27](https://liquidglassdesign.com/blog/ios-27-liquid-glass-changes)
- [Yarygin Tech: WWDC 2026](https://yarygintech.com/articles/wwdc-2026-ios-27-macos-27-improvements/)
- [iGeeksBlog: tuỳ chỉnh Liquid Glass bản 27](https://www.igeeksblog.com/customize-liquid-glass-in-ios-27-macos-27/)
- Liquid Glass trên web: [LogRocket](https://blog.logrocket.com/how-create-liquid-glass-effects-css-and-svg/), [Frontend Masters](https://frontendmasters.com/blog/?p=6644)
