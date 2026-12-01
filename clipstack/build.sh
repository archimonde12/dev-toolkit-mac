#!/bin/bash
# Build ClipStack from source. Offline: only the Swift compiler + Apple frameworks.
#   ./build.sh            → test + build + sign + verify  (output: build/ClipStack.app)
#   ./build.sh install    → same, then install to ~/Applications and launch
#
# Two processes:
#   ClipStack.app                         clipboard stack, hotkeys, Apple offline translation — NO network
#   └─ Contents/XPCServices/HaikuService.xpc  only sends text to api.anthropic.com — network: client only
set -euo pipefail
cd "$(dirname "$0")"

APP=build/ClipStack.app
XPC="$APP/Contents/XPCServices/HaikuService.xpc"
INSTALL_DIR="$HOME/Applications"
# Fixed signing identity (created once by ./make-cert.sh) → stable app identity, so the
# Accessibility permission survives rebuilds. Falls back to ad-hoc if it is missing.
SIGN_NAME="${SIGN_ID:-dev-toolkit-mac local signing}"
SIGN_HASH=$(security find-certificate -c "$SIGN_NAME" -Z "$HOME/Library/Keychains/login.keychain-db" 2>/dev/null \
  | awk '/SHA-1 hash:/ {print $3; exit}' || true)
SWIFT_FLAGS=(-swift-version 5 -O -target arm64-apple-macos26.0)

rm -rf build
mkdir -p build "$APP/Contents/MacOS" "$XPC/Contents/MacOS"

echo "▸ Tests"
swiftc "${SWIFT_FLAGS[@]}" Sources/Core/*.swift Sources/Net/*.swift Tests/main.swift -o build/run-tests
./build/run-tests

echo "▸ Build HaikuService.xpc (network: client)"
swiftc "${SWIFT_FLAGS[@]}" Sources/Net/*.swift Sources/Shared/*.swift Sources/HaikuService/*.swift \
  -o "$XPC/Contents/MacOS/HaikuService"
cp Resources/HaikuService-Info.plist "$XPC/Contents/Info.plist"

echo "▸ Build ClipStack.app (no network)"
swiftc "${SWIFT_FLAGS[@]}" Sources/Core/*.swift Sources/Shared/*.swift Sources/App/*.swift \
  -o "$APP/Contents/MacOS/ClipStack"
cp Resources/Info.plist "$APP/Contents/Info.plist"

if [[ -n "$SIGN_HASH" ]]; then
  SIGN="$SIGN_HASH"
  echo "▸ Sign (“$SIGN_NAME”, sandbox, hardened runtime) — service first, then app"
else
  SIGN="-"
  echo "▸ Sign (ad-hoc — chưa có chứng chỉ, chạy ./make-cert.sh để quyền Trợ năng không mất sau mỗi build)"
fi
codesign --force --sign "$SIGN" --options runtime \
  --entitlements Resources/HaikuService.entitlements "$XPC"
codesign --force --sign "$SIGN" --options runtime \
  --entitlements Resources/ClipStack.entitlements "$APP"

echo "▸ Verify"
./verify.sh "$APP"

if [[ "${1:-}" == "install" ]]; then
  echo "▸ Install → $INSTALL_DIR/ClipStack.app"
  osascript -e 'tell application id "local.clipstack" to quit' >/dev/null 2>&1 || true
  for _ in 1 2 3 4 5; do pgrep -x ClipStack >/dev/null || break; sleep 0.3; done
  pkill -x ClipStack 2>/dev/null || true   # fallback if the polite quit was refused
  sleep 0.3
  mkdir -p "$INSTALL_DIR"
  rm -rf "$INSTALL_DIR/ClipStack.app"
  ditto "$APP" "$INSTALL_DIR/ClipStack.app"
  open "$INSTALL_DIR/ClipStack.app"
  if [[ "$SIGN" == "-" ]]; then
    echo "Đã cài và mở. Chữ ký ad-hoc đổi sau mỗi build: vào Cài đặt › Trợ năng, xoá ClipStack cũ (−), thêm lại (+)."
  else
    echo "Đã cài và mở. Quyền Trợ năng đã cấp vẫn giữ nguyên (cùng chứng chỉ ký)."
  fi
fi

echo "✔ Xong: $APP"
