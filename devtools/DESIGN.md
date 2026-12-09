# Dev Tools: thiết kế

Skill dm-web đọc file này trước khi làm UI. Lệch với thư viện thì file này thắng, trừ quy tắc [cố định].
Mới có mục Quyết định; các mục khác (hướng đi, token, component dùng chung) chưa lập, chạy `/dm-web init` khi cần.

## Quyết định
| Ngày | Quyết định | Vì sao |
|---|---|---|
| 2026-12-09 | Liquid Glass chỉ ở cột trang con (subnav) và các lớp nổi (dropdown, bong bóng, ⌘K, toast). Rail giữ khối tối đặc; cột nội dung giữ nền đặc. | Rail và cột trang con cùng là kính thì người dùng không phân biệt được menu chính với menu phụ (người dùng chọn phương án C, design-review/2026-12-09-nav-levels.html). HIG: không dùng kính ở lớp nội dung. |
| 2026-12-09 | Bật/tắt kính bằng class `html.glass` do app đặt theo Reduce Transparency và Increase Contrast của macOS, không bằng media query. | WKWebView trả false cho `prefers-reduced-transparency` ở mọi giá trị. |

## Chưa rõ
- Tương phản chữ của cột trang con trên kính native: phụ thuộc hình nền desktop, chưa đo.
