#!/bin/bash
# Builds the Mac desktop widget (macwidget/) and puts it inside a built Gremlets.app as
# Contents/PlugIns/GremletsWidget.appex. Usage: scripts/build-mac-widget.sh <Gremlets.app> [--universal]
# Works with just the Command Line Tools: GremletsCore and the widget are compiled with swiftc, once per chip.
# Signing is left to the caller (bundle.sh, or the release kit), with macwidget/GremletsWidget.entitlements.
set -euo pipefail
cd "$(dirname "$0")/.."
APP="${1:?usage: scripts/build-mac-widget.sh <Gremlets.app> [--universal]}"
ARCHS="arm64"; [[ "${2:-}" == "--universal" ]] && ARCHS="arm64 x86_64"
MIN=14.0   # desktop widgets arrived in macOS 14 Sonoma; on macOS 13 Gremlets runs as before, without one
W=".build-macwidget"
rm -rf "$W"; mkdir -p "$W"

BINS=()
for a in $ARCHS; do
  T="$a-apple-macos$MIN"; D="$W/$a"; mkdir -p "$D"
  swiftc -O -wmo -parse-as-library -application-extension -target "$T" -module-name GremletsCore \
    -emit-module -emit-module-path "$D/GremletsCore.swiftmodule" -emit-library -static -o "$D/libGremletsCore.a" \
    Sources/GremletsCore/*.swift
  swiftc -O -wmo -parse-as-library -application-extension -target "$T" -module-name GremletsWidget \
    -I "$D" -L "$D" -lGremletsCore -Xlinker -application_extension \
    macwidget/*.swift ios/Shared/GremletScene.swift ios/Shared/SpriteBook.swift -o "$D/GremletsWidget"
  BINS+=("$D/GremletsWidget")
done

EX="$APP/Contents/PlugIns/GremletsWidget.appex"
rm -rf "$EX"; mkdir -p "$EX/Contents/MacOS" "$EX/Contents/Resources/Sprites"
lipo -create "${BINS[@]}" -output "$EX/Contents/MacOS/GremletsWidget"

# The sprite sheets, laid out the way SpriteBook reads them (same as ios/scripts/sync-sprites.sh).
for d in Species/*/; do
  id=$(basename "$d")
  [ -f "$d/sheet.png" ] && [ -f "$d/sheet.json" ] || continue
  mkdir -p "$EX/Contents/Resources/Sprites/$id"
  cp "$d/sheet.png" "$d/sheet.json" "$d/species.json" "$EX/Contents/Resources/Sprites/$id/"
done
cp Species/index.json "$EX/Contents/Resources/Sprites/index.json"

HOST="$APP/Contents/Info.plist"
SHORT=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$HOST")
BUILD=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$HOST")
cat > "$EX/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>GremletsWidget</string>
  <key>CFBundleDisplayName</key><string>Gremlets</string>
  <key>CFBundleIdentifier</key><string>com.braydonhart.gremlets.widget</string>
  <key>CFBundleExecutable</key><string>GremletsWidget</string>
  <key>CFBundlePackageType</key><string>XPC!</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleShortVersionString</key><string>${SHORT}</string>
  <key>CFBundleVersion</key><string>${BUILD}</string>
  <key>LSMinimumSystemVersion</key><string>${MIN}</string>
  <key>NSExtension</key><dict>
    <key>NSExtensionPointIdentifier</key><string>com.apple.widgetkit-extension</string>
  </dict>
</dict>
</plist>
PLIST
echo "Widget: $EX ($ARCHS)"
