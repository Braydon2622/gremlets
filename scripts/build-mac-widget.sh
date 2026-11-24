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
# The widget's Show on Mac buttons are App Intents. macOS only runs them if the widget carries
# Metadata.appintents, which Xcode's appintentsmetadataprocessor writes. With Xcode installed, build with its toolchain
# and write that file; with only the Command Line Tools the widget still builds, but its buttons just open Gremlets.
XCODE=/Applications/Xcode.app/Contents/Developer
if [ -z "${DEVELOPER_DIR:-}" ] && [ -d "$XCODE" ]; then export DEVELOPER_DIR="$XCODE"; fi
PROCESSOR="$(xcrun --find appintentsmetadataprocessor 2>/dev/null || true)"
PROTOCOLS='["AnyResolverProviding","AppEntity","AppEnum","AppExtension","AppIntent","AppIntentsPackage","AppShortcutProviding","AppShortcutsProvider","AppUnionValue","AppUnionValueCasesProviding","DynamicOptionsProvider","EntityQuery","ExtensionPointDefining","IntentValueQuery","Resolver","TransientEntity","_IntentValueRepresentable"]'
echo "$PROTOCOLS" > "$W/protocols.json"
SOURCES=(macwidget/*.swift ios/Shared/GremletScene.swift ios/Shared/SpriteBook.swift ios/Shared/ArtBook.swift ios/Shared/Ecosystem.swift ios/Shared/ShowOnMac.swift ios/Shared/Diorama.swift ios/Shared/StatsCards.swift)

BINS=()
for a in $ARCHS; do
  T="$a-apple-macos$MIN"; D="$W/$a"; mkdir -p "$D"
  swiftc -O -wmo -parse-as-library -application-extension -target "$T" -module-name GremletsCore \
    -emit-module -emit-module-path "$D/GremletsCore.swiftmodule" -emit-library -static -o "$D/libGremletsCore.a" \
    Sources/GremletsCore/*.swift
  CONST=()
  [ -n "$PROCESSOR" ] && CONST=(-emit-const-values-path "$D/GremletsWidget.swiftconstvalues"
                                 -Xfrontend -const-gather-protocols-file -Xfrontend "$W/protocols.json"
                                 -Xlinker -dependency_info -Xlinker "$D/deps.dat")
  swiftc -O -wmo -parse-as-library -application-extension -target "$T" -module-name GremletsWidget \
    -I "$D" -L "$D" -lGremletsCore -Xlinker -application_extension ${CONST[@]+"${CONST[@]}"} \
    "${SOURCES[@]}" -o "$D/GremletsWidget"
  BINS+=("$D/GremletsWidget")
done

EX="$APP/Contents/PlugIns/GremletsWidget.appex"
rm -rf "$EX"; mkdir -p "$EX/Contents/MacOS" "$EX/Contents/Resources/Sprites"
lipo -create "${BINS[@]}" -output "$EX/Contents/MacOS/GremletsWidget"

if [ -n "$PROCESSOR" ]; then
  a="${ARCHS%% *}"; D="$W/$a"
  printf '%s\n' "${SOURCES[@]/#/$PWD/}" > "$W/sources.list"
  echo "$PWD/$D/GremletsWidget.swiftconstvalues" > "$W/const.list"
  : > "$W/meta.list"; : > "$W/static.list"
  "$PROCESSOR" --toolchain-dir "$DEVELOPER_DIR/Toolchains/XcodeDefault.xctoolchain" --module-name GremletsWidget \
    --sdk-root "$(xcrun --sdk macosx --show-sdk-path)" --xcode-version "$(xcodebuild -version | awk '/Build/ {print $3}')" \
    --platform-family macOS --deployment-target "$MIN" --bundle-identifier com.braydonhart.gremlets.widget \
    --output "$EX/Contents/Resources" --target-triple "$a-apple-macos$MIN" --binary-file "$D/GremletsWidget" \
    --dependency-file "$D/deps.dat" --stringsdata-file "$W/shortcuts.stringsdata" \
    --source-file-list "$W/sources.list" --metadata-file-list "$W/meta.list" --static-metadata-file-list "$W/static.list" \
    --swift-const-vals-list "$W/const.list" --compile-time-extraction --deployment-aware-processing \
    --no-app-shortcuts-localization > "$W/appintents.log" 2>&1 \
    || { cat "$W/appintents.log"; echo "App Intents metadata failed" >&2; exit 1; }
  [ -d "$EX/Contents/Resources/Metadata.appintents" ] || { cat "$W/appintents.log"; echo "no Metadata.appintents" >&2; exit 1; }
fi

# The sprite sheets, laid out the way SpriteBook reads them (same as ios/scripts/sync-sprites.sh).
for d in Species/*/; do
  id=$(basename "$d")
  [ -f "$d/sheet.png" ] && [ -f "$d/sheet.json" ] || continue
  mkdir -p "$EX/Contents/Resources/Sprites/$id"
  cp "$d/sheet.png" "$d/sheet.json" "$d/species.json" "$EX/Contents/Resources/Sprites/$id/"
done
cp Species/index.json "$EX/Contents/Resources/Sprites/index.json"
# The Mac's own art for the scenes (ios/Shared/Art, from Gremlets --export-widget-art).
cp -R ios/Shared/Art "$EX/Contents/Resources/Art"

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
