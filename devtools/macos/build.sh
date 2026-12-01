#!/bin/zsh
# Builds "Dev Tools.app" (menu bar app with CPU/RAM + desktop widget) into ~/Applications.
# Re-run after editing index.html, *.swift, Stats/*.swift or DevToolsWidget.swift.
set -euo pipefail
here=${0:A:h}
app="$HOME/Applications/Dev Tools.app"
appex="$app/Contents/PlugIns/DevToolsWidget.appex"
tmp=$(mktemp -d)
sdk=$(xcrun --show-sdk-path)
target=arm64-apple-macos14.0

# 0. CPU/RAM tests (Stats/, merged from MiniStats). Runs before anything touches the installed app.
swiftc -O -target $target -o "$tmp/run-tests" "$here"/Stats/Stats.swift "$here"/Stats/Trend.swift "$here"/Stats/Rates.swift "$here/Tests/main.swift"
"$tmp/run-tests"

# 1. Menu bar app (+ CPU/RAM in the status item and right-click dashboard)
swiftc -O -target $target -o "$tmp/DevTools" "$here/main.swift" "$here/DevTools.swift" "$here"/Stats/*.swift \
  -framework AppKit -framework WebKit -framework Carbon \
  -framework CoreWLAN -framework IOKit -framework SystemConfiguration

# 2. Widget extension. Compiled in two steps so the compiler emits the constant values that
#    appintentsmetadataprocessor needs; without Metadata.appintents the widget buttons do nothing.
print -r -- '["AppIntent","EntityQuery","AppEntity","TransientEntity","AppEnum","AppShortcutsProvider","AnyResolverProviding","AppIntentsPackage","DynamicOptionsProvider","WidgetConfigurationIntent"]' > "$tmp/protocols.json"
xcrun swiftc -frontend -c -primary-file "$here/DevToolsWidget.swift" -target $target -sdk "$sdk" \
  -parse-as-library -application-extension -O -module-name DevToolsWidget -o "$tmp/widget.o" \
  -emit-const-values-path "$tmp/DevToolsWidget.swiftconstvalues" -const-gather-protocols-file "$tmp/protocols.json"
swiftc -target $target -application-extension "$tmp/widget.o" -o "$tmp/DevToolsWidget" \
  -Xlinker -e -Xlinker _NSExtensionMain -framework WidgetKit -framework SwiftUI -framework AppIntents
print -r -- "$here/DevToolsWidget.swift" > "$tmp/sources.txt"
print -r -- "$tmp/DevToolsWidget.swiftconstvalues" > "$tmp/consts.txt"
xcrun appintentsmetadataprocessor --output "$tmp/meta" --force --quiet-warnings \
  --toolchain-dir "$(xcode-select -p)/Toolchains/XcodeDefault.xctoolchain" --module-name DevToolsWidget \
  --sdk-root "$sdk" --xcode-version "$(xcodebuild -version | awk '/Build/{print $3}')" \
  --platform-family macOS --deployment-target 14.0 --target-triple $target \
  --binary-file "$tmp/DevToolsWidget" --source-file-list "$tmp/sources.txt" --swift-const-vals-list "$tmp/consts.txt" 2>/dev/null
[[ -f "$tmp/meta/Metadata.appintents/extract.actionsdata" ]] || { echo "App Intents metadata missing" >&2; exit 1; }

# 3. Assemble bundle
pkill -x DevTools 2>/dev/null || true
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$appex/Contents/MacOS" "$appex/Contents/Resources"
mv "$tmp/DevTools" "$app/Contents/MacOS/DevTools"
cp "$here/../index.html" "$app/Contents/Resources/index.html"
[[ -f "$here/AppIcon.icns" ]] && cp "$here/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns"
mv "$tmp/DevToolsWidget" "$appex/Contents/MacOS/DevToolsWidget"
cp -R "$tmp/meta/Metadata.appintents" "$appex/Contents/Resources/"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Dev Tools</string>
  <key>CFBundleDisplayName</key><string>Dev Tools</string>
  <key>CFBundleIdentifier</key><string>local.devtools.menubar</string>
  <key>CFBundleExecutable</key><string>DevTools</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.1</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLName</key><string>local.devtools</string>
    <key>CFBundleURLSchemes</key><array><string>devtools</string></array>
  </dict></array>
</dict></plist>
PLIST

cat > "$appex/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.devtools.menubar.widget</string>
  <key>CFBundleExecutable</key><string>DevToolsWidget</string>
  <key>CFBundleName</key><string>Dev Tools Widget</string>
  <key>CFBundleDisplayName</key><string>Dev Tools</string>
  <key>CFBundlePackageType</key><string>XPC!</string>
  <key>CFBundleShortVersionString</key><string>1.1</string>
  <key>CFBundleVersion</key><string>2</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSExtension</key><dict>
    <key>NSExtensionPointIdentifier</key><string>com.apple.widgetkit-extension</string>
  </dict>
</dict></plist>
PLIST

# 4. Sign inside-out, ad hoc. Widget extensions must be sandboxed.
codesign --force -s - --entitlements "$here/DevToolsWidget.entitlements" "$appex"
codesign --force -s - "$app"
rm -rf "$tmp"

/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$app"
open "$app"
echo "Built and launched: $app"
