#!/bin/bash
# Security self-check of a built ClipStack.app.
#   ./verify.sh [path/to/ClipStack.app]
# Main app: sandbox, NO network. HaikuService.xpc: sandbox, outgoing network only, one host in code.
set -euo pipefail
APP="${1:-build/ClipStack.app}"
BIN="$APP/Contents/MacOS/ClipStack"
XPC="$APP/Contents/XPCServices/HaikuService.xpc"
XBIN="$XPC/Contents/MacOS/HaikuService"
fail() { echo "  ✘ $*"; exit 1; }
pass() { echo "  ✔ $*"; }
ents() { codesign -d --entitlements - --xml "$1" 2>/dev/null | grep -o "<key>[^<]*</key>" | sed 's/<[^>]*>//g' | sort | tr '\n' ' '; }
NETSYMS="_connect$|_socket$|_sendto$|_getaddrinfo$|URLSession|NWConnection|NWPathMonitor|CFSocket|CFStream|CFHTTP|WebKit"

codesign --verify --strict --deep "$APP" 2>/dev/null && pass "chữ ký hợp lệ (app + service)" || fail "chữ ký hỏng"

echo "ClipStack.app (giữ lịch sử clipboard):"
[[ "$(ents "$APP")" == "com.apple.security.app-sandbox " ]] \
  && pass "chỉ có App Sandbox — KHÔNG có quyền mạng, không đọc file" \
  || fail "entitlement không đúng: $(ents "$APP")"
NET=$(nm -u "$BIN" | grep -E "$NETSYMS" || true)
[[ -z "$NET" ]] && pass "binary không gọi API mạng nào" || fail "binary app có symbol mạng: $NET"

echo "HaikuService.xpc (chỉ gửi text lên Anthropic khi chọn Claude Haiku):"
[[ -f "$XBIN" ]] || fail "thiếu HaikuService.xpc"
[[ "$(ents "$XPC")" == "com.apple.security.app-sandbox com.apple.security.network.client " ]] \
  && pass "App Sandbox + chỉ kết nối RA (network.client), không nhận kết nối vào, không đọc file" \
  || fail "entitlement không đúng: $(ents "$XPC")"
HOSTS=$(strings "$XBIN" | grep -oE "https?://[A-Za-z0-9./_-]+" | sort -u | tr '\n' ' ')
[[ "$HOSTS" == "https://api.anthropic.com/v1/messages " ]] \
  && pass "địa chỉ duy nhất trong code: https://api.anthropic.com/v1/messages" \
  || fail "địa chỉ lạ trong service: $HOSTS"
CLIP=$(nm -u "$XBIN" | grep -E "NSPasteboard|AppKit" || true)
[[ -z "$CLIP" ]] && pass "service không đụng tới clipboard (không link AppKit)" || fail "service dùng clipboard: $CLIP"

for B in "$BIN" "$XBIN"; do
  LIBS=$(otool -L "$B" | tail -n +2 | awk '{print $1}' | grep -vE "^/System/Library/|^/usr/lib/" || true)
  [[ -z "$LIBS" ]] || fail "thư viện ngoài trong $(basename "$B"): $LIBS"
done
pass "cả hai chỉ liên kết thư viện hệ thống của Apple"
