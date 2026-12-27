#!/bin/bash
# Copies the public Gremlets' sprite sheets (sheet.png + sheet.json + species.json) from Species/ into
# ios/Shared/Sprites, which both the iPhone app and the widget bundle. The Version One and Version Two families never
# ship on the phone; any species a computer reports that isn't bundled is drawn as a bundled stand-in (SpriteBook).
# Run it after spritegen changes the art.
set -euo pipefail
cd "$(dirname "$0")/../.."
out=ios/Shared/Sprites
rm -rf "$out"; mkdir -p "$out"
python3 - "$out" <<'PY'
import json, os, shutil, sys
out = sys.argv[1]
index = json.load(open("Species/index.json", encoding="utf-8"))
keep = []
for s in index["species"]:
    d = os.path.join("Species", s["id"])
    if s.get("family") in ("versionone", "versiontwo") or not all(os.path.exists(os.path.join(d, f)) for f in ("sheet.png", "sheet.json")):
        continue
    os.makedirs(os.path.join(out, s["id"]))
    for f in ("sheet.png", "sheet.json", "species.json"):
        shutil.copy(os.path.join(d, f), os.path.join(out, s["id"], f))
    keep.append(s)
index["species"] = keep
with open(os.path.join(out, "index.json"), "w", encoding="utf-8") as f:
    f.write(json.dumps(index, indent=2, separators=(",", " : "), sort_keys=True, ensure_ascii=False))
PY
echo "Copied $(ls -d "$out"/*/ | wc -l | tr -d ' ') species to $out ($(du -sh "$out" | cut -f1))"
