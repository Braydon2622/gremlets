#!/bin/bash
# Renders the widget designs to PNGs (ios/scripts/previews/main.swift), so they can be looked at without a phone.
# Usage: ios/scripts/render-previews.sh [out dir]   (default /tmp/gpreviews)
set -euo pipefail
cd "$(dirname "$0")/../.."
OUT="${1:-/tmp/gpreviews}"
B=.build-previews
rm -rf "$B"; mkdir -p "$B/Sprites" "$OUT"
XCODE=/Applications/Xcode.app/Contents/Developer
if [ -z "${DEVELOPER_DIR:-}" ] && [ -d "$XCODE" ]; then export DEVELOPER_DIR="$XCODE"; fi
T="$(uname -m)-apple-macos14.0"
swiftc -O -wmo -parse-as-library -target "$T" -module-name GremletsCore -emit-module -emit-module-path "$B/GremletsCore.swiftmodule" \
  -emit-library -static -o "$B/libGremletsCore.a" Sources/GremletsCore/*.swift
swiftc -O -parse-as-library -target "$T" -I "$B" -L "$B" -lGremletsCore -o "$B/previews" \
  ios/scripts/previews/main.swift ios/scripts/previews/Screenshots.swift ios/Shared/GremletScene.swift ios/Shared/SpriteBook.swift ios/Shared/ArtBook.swift ios/Shared/Ecosystem.swift ios/Shared/Diorama.swift \
  ios/Shared/StatsCards.swift ios/Shared/ShowOnMac.swift
for d in Species/*/; do
  id=$(basename "$d"); [ -f "$d/sheet.png" ] || continue
  mkdir -p "$B/Sprites/$id"; cp "$d/sheet.png" "$d/sheet.json" "$d/species.json" "$B/Sprites/$id/"
done
cp Species/index.json "$B/Sprites/"; cp -R ios/Shared/Art "$B/Art"
"$B/previews" "$OUT"
