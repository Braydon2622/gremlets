#!/usr/bin/env bash
# Builds Gremlets for Windows from a Mac (or Linux): syncs the sprites, makes the icon and manifest,
# tests, renders the preview PNGs, cross-compiles x64 and arm64, and zips them into dist/.
set -euo pipefail
cd "$(dirname "$0")"

GO="${GO:-}"
if [ -z "$GO" ]; then
  if [ -x "$HOME/sdk/go1.27.5/bin/go" ]; then GO="$HOME/sdk/go1.27.5/bin/go"; else GO="$(command -v go)"; fi
fi
VERSION="${VERSION:-1.0.0}"
export CGO_ENABLED=0

echo "== sprites";   "$GO" run ./tools/syncassets ../Species assets/species
echo "== resources"; "$GO" run ./tools/mkres -version "$VERSION" -out cmd/gremlets -ico build/Gremlets.ico
echo "== vet";       "$GO" vet ./...
GOOS=windows GOARCH=amd64 "$GO" vet ./...
GOOS=windows GOARCH=arm64 "$GO" vet ./...
echo "== test";      "$GO" test ./...
echo "== preview";   "$GO" run ./cmd/preview -out preview

echo "== build"
flags=(-trimpath -ldflags "-H=windowsgui -s -w -buildid=")
GOOS=windows GOARCH=amd64 "$GO" build "${flags[@]}" -o build/Gremlets.exe ./cmd/gremlets
GOOS=windows GOARCH=arm64 "$GO" build "${flags[@]}" -o build/Gremlets-arm64.exe ./cmd/gremlets

echo "== zip"
mkdir -p dist
rm -f dist/Gremlets-Windows.zip
cp packaging/README.txt build/README.txt
(cd build && zip -X -q ../dist/Gremlets-Windows.zip Gremlets.exe Gremlets-arm64.exe README.txt)
ls -l build/Gremlets.exe build/Gremlets-arm64.exe dist/Gremlets-Windows.zip
