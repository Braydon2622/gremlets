#!/bin/bash
# Copies each species' sprite sheet (sheet.png + sheet.json + species.json) from Species/ into ios/Shared/Sprites,
# which both the iPhone app and the widget bundle. Run it after spritegen changes the art.
set -euo pipefail
cd "$(dirname "$0")/../.."
out=ios/Shared/Sprites
rm -rf "$out"; mkdir -p "$out"
for d in Species/*/; do
  id=$(basename "$d")
  [ -f "$d/sheet.png" ] && [ -f "$d/sheet.json" ] || continue
  mkdir -p "$out/$id"
  cp "$d/sheet.png" "$d/sheet.json" "$d/species.json" "$out/$id/"
done
cp Species/index.json "$out/index.json"
echo "Copied $(ls -d "$out"/*/ | wc -l | tr -d ' ') species to $out ($(du -sh "$out" | cut -f1))"
