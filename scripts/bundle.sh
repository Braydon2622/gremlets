#!/bin/bash
# Builds build/Gremlets.app (release). Usage: scripts/bundle.sh [--universal] [--public]
#   --public  The download for braydonhartai.com: compiled with PUBLIC_BUILD, so the personal extras are left out. Builds into its own .build-public* folders and writes
#             build/public/Gremlets.app plus build/public/Gremlets-mac.zip, and fails if a private name is in the app.
set -euo pipefail
cd "$(dirname "$0")/.."

UNIVERSAL=0; PUBLIC=0
for a in "$@"; do
  case "$a" in
    --universal) UNIVERSAL=1 ;;
    --public) PUBLIC=1 ;;
    *) echo "Unknown option: $a" >&2; exit 2 ;;
  esac
done
FLAGS=""; SCRATCH=".build"; OUT="build"
if [[ $PUBLIC == 1 ]]; then FLAGS="-Xswiftc -DPUBLIC_BUILD"; SCRATCH=".build-public"; OUT="build/public"; fi

swift build -c release --product Gremlets --scratch-path "$SCRATCH" $FLAGS
BIN="$(swift build -c release --product Gremlets --scratch-path "$SCRATCH" $FLAGS --show-bin-path)/Gremlets"
if [[ $UNIVERSAL == 1 ]]; then
  # Apple silicon + Intel in one app. Two separate builds glued together with lipo, which works with just the
  # Command Line Tools (swift build --arch arm64 --arch x86_64 needs the full Xcode).
  swift build -c release --product Gremlets --triple x86_64-apple-macosx13.0 --scratch-path "$SCRATCH-x86" $FLAGS
  mkdir -p "$OUT"
  lipo -create "$BIN" "$SCRATCH-x86/release/Gremlets" -output "$OUT/Gremlets-universal"
  BIN="$OUT/Gremlets-universal"
fi

APP="$OUT/Gremlets.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Species"
cp "$BIN" "$APP/Contents/MacOS/Gremlets"
# Ship only what the app loads (skip preview.png contact sheets).
# Gremlets Version Two are only for the vinyl toys: Braydon's own build has them for testing, the public one doesn't.
for d in Species/*/; do
  id=$(basename "$d")
  if [ "$PUBLIC" = 1 ] && grep -q '"versiontwo"' "$d"species.json; then continue; fi
  mkdir -p "$APP/Contents/Resources/Species/$id"
  cp "$d"sheet.png "$d"sheet.json "$d"species.json "$APP/Contents/Resources/Species/$id/"
done
# The Claude Code hook, for the menu's one-click "Set Up the iPhone Remote" (ClaudeSetup.swift).
cp scripts/gremlet-phone-gate "$APP/Contents/Resources/gremlet-phone-gate"
cp scripts/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"


# Marketing version from the newest tag (v2.0.0 -> 2.0.0); build number = commit count.
SHORT=${GREMLETS_VERSION:-$(git describe --tags --abbrev=0 2>/dev/null | sed "s/^v//")}; SHORT=${SHORT:-0.1.0}
VERSION=$(git rev-list --count HEAD 2>/dev/null || echo 1)
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Gremlets</string>
  <key>CFBundleDisplayName</key><string>Gremlets</string>
  <key>CFBundleIdentifier</key><string>com.braydonhart.gremlets</string>
  <key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>Gremlets</string><key>CFBundleURLSchemes</key><array><string>gremlets</string></array></dict></array>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleExecutable</key><string>Gremlets</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${SHORT}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSCalendarsFullAccessUsageDescription</key><string>So a Gremlet can hold up a little clock five minutes before your meetings (start times and titles only; nothing leaves your Mac).</string>
  <key>NSMicrophoneUsageDescription</key><string>So you can speak your message to the main chat instead of typing it. Only while the mic button is on.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>So what you say to the main chat turns into text in the message box, for you to check before you send.</string>
  <key>NSCalendarsUsageDescription</key><string>So a Gremlet can hold up a little clock five minutes before your meetings (start times and titles only; nothing leaves your Mac).</string>
</dict>
</plist>
PLIST
# Signing. The public download is signed with a Developer ID (hardened runtime, timestamp) when one is in the
# keychain, then notarized below. The personal build uses a stable local identity if there is one
# ("Gremlets Developer", made in Keychain Access → Certificate Assistant): macOS then keeps its permissions
# (Automation, Accessibility, Keychain) across rebuilds. Without either, ad-hoc.
# The public binary keeps no debug map: it would list this Mac's paths and the names of left-out private files.
if [[ $PUBLIC == 1 ]]; then strip -S -x "$APP/Contents/MacOS/Gremlets"; fi
DEVID=$(security find-identity -v -p codesigning 2>/dev/null | grep -o '"Developer ID Application: [^"]*"' | head -1 | tr -d '"')
if [[ $PUBLIC == 1 && -n "$DEVID" && -z "${GREMLETS_SIGN:-}" ]]; then
  codesign --force --options runtime --timestamp --entitlements "$(dirname "$0")/Gremlets.entitlements" --sign "$DEVID" "$APP"
  echo "Signed with \"$DEVID\" (hardened runtime)"
else
  DEVID=""
  IDENTITY="${GREMLETS_SIGN:-Gremlets Developer}"
  if security find-identity -p codesigning 2>/dev/null | grep -q "\"$IDENTITY\""; then
    codesign --force --sign "$IDENTITY" "$APP"
    echo "Signed with \"$IDENTITY\""
  else
    codesign --force --sign - "$APP"
  fi
fi
echo "Built $APP"

if [[ $PUBLIC == 1 ]]; then
  # Last line of defence: none of Braydon's own projects may be in the public app.
  PRIVATE='Lucid|Azoki|PredictionBot|crypto-bot|TradersPost|Tradovate|MNQ|Back Office|DiscordWatcher|AmazonSource|amazon listings|chat\.db|Crypto Aquarium|futures farm|farm is green|store took'
  if LC_ALL=C grep -a -E -i -q "$PRIVATE|/Users/" "$APP/Contents/MacOS/Gremlets"; then
    echo "STOP: the public app still contains private text:" >&2
    strings "$APP/Contents/MacOS/Gremlets" | grep -E -i "$PRIVATE" | sort -u | head -20 >&2
    exit 1
  fi
  rm -f "$OUT/Gremlets-mac.zip"
  ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/Gremlets-mac.zip"
  # Notarize with Apple when a notarytool profile is saved (once: xcrun notarytool store-credentials gremlets-notary
  # --apple-id YOU --team-id TEAM, with an app-specific password). Then staple the ticket and zip again.
  NOTARY="${GREMLETS_NOTARY:-firstsnow}"   # the saved Apple login the AppleRelease kit uses
  if [[ -n "$DEVID" ]] && xcrun notarytool history --keychain-profile "$NOTARY" >/dev/null 2>&1; then
    echo "Notarizing (a few minutes)…"
    xcrun notarytool submit "$OUT/Gremlets-mac.zip" --keychain-profile "$NOTARY" --wait | tail -3
    xcrun stapler staple "$APP"
    spctl -a -vv "$APP" 2>&1 | head -2
    rm -f "$OUT/Gremlets-mac.zip"
    ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/Gremlets-mac.zip"
  elif [[ -n "$DEVID" ]]; then
    echo "Not notarized: no notarytool profile \"$NOTARY\" saved (see the comment above this line)."
  fi
  echo "Public download: $OUT/Gremlets-mac.zip (private-name check passed)"
fi
