#!/bin/bash
# Self-check that a built MiniStats.app cannot reach the network.
#   ./verify.sh [path/to/MiniStats.app]
set -euo pipefail
APP="${1:-build/MiniStats.app}"
BIN="$APP/Contents/MacOS/MiniStats"
fail() { echo "  ✘ $*"; exit 1; }
pass() { echo "  ✔ $*"; }

codesign --verify --strict "$APP" 2>/dev/null && pass "chữ ký hợp lệ" || fail "chữ ký hỏng"

ENT=$(codesign -d --entitlements - --xml "$APP" 2>/dev/null)
echo "$ENT" | grep -q "<key>com.apple.security.app-sandbox</key><true/>" \
  && pass "App Sandbox: BẬT" || fail "App Sandbox không bật"
if echo "$ENT" | grep -q "com.apple.security.network"; then
  fail "có entitlement mạng"
else
  pass "không có entitlement mạng (network.client/server) → kernel chặn mọi kết nối"
fi
OTHER=$(echo "$ENT" | grep -o "<key>[^<]*</key>" | grep -v "app-sandbox" || true)
[[ -z "$OTHER" ]] && pass "không có entitlement nào khác (không đọc file, không camera/mic…)" \
  || fail "entitlement lạ: $OTHER"

NET=$(nm -u "$BIN" | grep -E "_connect$|_socket$|_sendto$|_getaddrinfo$|URLSession|NWConnection|NWPathMonitor|CFSocket|CFStream|CFHTTP|WebKit" || true)
[[ -z "$NET" ]] && pass "binary không gọi API mạng nào" || fail "binary có symbol mạng: $NET"

LIBS=$(otool -L "$BIN" | tail -n +2 | awk '{print $1}' | grep -vE "^/System/Library/|^/usr/lib/" || true)
[[ -z "$LIBS" ]] && pass "chỉ liên kết thư viện hệ thống của Apple" || fail "thư viện ngoài: $LIBS"
