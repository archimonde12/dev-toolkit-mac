#!/bin/bash
# Build MiniStats from source. Offline: only the Swift compiler + Apple frameworks.
#   ./build.sh            → test + build + sign + verify  (output: build/MiniStats.app)
#   ./build.sh install    → same, then install to ~/Applications and launch
set -euo pipefail
cd "$(dirname "$0")"

APP=build/MiniStats.app
INSTALL_DIR="$HOME/Applications"
SWIFT_FLAGS=(-swift-version 5 -O -target arm64-apple-macos13.0)

rm -rf build
mkdir -p build "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "▸ Tests"
swiftc "${SWIFT_FLAGS[@]}" Sources/Core/*.swift Tests/main.swift -o build/run-tests
./build/run-tests

echo "▸ Build"
swiftc "${SWIFT_FLAGS[@]}" Sources/Core/*.swift Sources/App/*.swift -o "$APP/Contents/MacOS/MiniStats"
cp Resources/Info.plist "$APP/Contents/Info.plist"

echo "▸ Sign (ad-hoc, sandbox, hardened runtime)"
codesign --force --sign - --options runtime \
  --entitlements Resources/MiniStats.entitlements "$APP"

echo "▸ Verify"
./verify.sh "$APP"

if [[ "${1:-}" == "install" ]]; then
  echo "▸ Install → $INSTALL_DIR/MiniStats.app"
  osascript -e 'tell application id "local.ministats" to quit' >/dev/null 2>&1 || true
  for _ in 1 2 3 4 5; do pgrep -x MiniStats >/dev/null || break; sleep 0.3; done
  pkill -x MiniStats 2>/dev/null || true   # fallback if the polite quit was refused
  sleep 0.3
  mkdir -p "$INSTALL_DIR"
  rm -rf "$INSTALL_DIR/MiniStats.app"
  ditto "$APP" "$INSTALL_DIR/MiniStats.app"
  open "$INSTALL_DIR/MiniStats.app"
  echo "Đã cài và mở."
fi

echo "✔ Xong: $APP"
