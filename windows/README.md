# Gremlets for Windows

The Windows version of Gremlets: the 50 free Gremlets walking along the top of the taskbar, hopping onto
windows, riding along when one is dragged, napping when you're away, tending a strip of grass and flowers
along the bottom of each screen, and keeping Claude Code company. Pure Go, no cgo, cross-compiled from a Mac.

## Build

```bash
./build.sh            # sync sprites, make icon + manifest, vet, test, preview PNGs, build x64 + arm64, zip
VERSION=1.1.0 ./build.sh
```

Output: `build/Gremlets.exe`, `build/Gremlets-arm64.exe`, `dist/Gremlets-Windows.zip` (both exes plus
`packaging/README.txt`). `build.sh` uses `~/sdk/go1.27.5/bin/go` if present, else `go` on the PATH (or `GO=...`).

Pieces on their own:

```bash
go run ./tools/syncassets ../Species assets/species   # copy every non-"versiontwo" species (go:embed can't reach ../)
go run ./tools/mkres -out cmd/gremlets                 # icon (mossfawn's idle frame), manifest, version → .syso
go test ./...                                          # engine, sprites, grass, compositor, settings
GOOS=windows GOARCH=amd64 go vet ./...
go run ./cmd/preview -out preview                      # fake 1920×1080 desktop → preview/scene-*.png
```

There is no Windows machine in the loop: the logic is platform-independent and tested on the Mac, and
`cmd/preview` runs the same simulation and compositor against a fake desktop (a taskbar, two windows, one
of which slides and then closes, Claude working for a while, a pointer petting someone) and writes PNGs.

## Layout

```
assets/              embedded species (synced, not edited by hand)
cmd/gremlets/        main (Windows) + a stub for other systems; rsrc_windows_*.syso from tools/mkres
cmd/preview/         fake desktop → PNG snapshots
internal/sprite/     Aseprite sheet + species.json parsing, animation timing, alpha hit masks
internal/sim/        the world: physics (y down, desktop pixels × DPI scale), surfaces from screens and
                     windows (occlusion by windows in front), riding, drag/throw, petting, utility-AI
                     brain with a pace bias, garden (watering, planting, mowing), Claude worker
internal/render/     grass carpet (tapered ends, always green), particles and props, per-monitor layer:
                     premultiplied BGRA with dirty-rectangle redraws
internal/app/        settings.json, first-run picks, the Claude Code activity check (file times only)
internal/aistats/    "Strava for AI": a port of the Mac's AIUsage*.swift and AIStatsRelay.swift (same rules,
                     same JSON, same NoteSeal), the log scanner, and the feed that posts to ntfy.sh
internal/win/        *_windows.go: overlays (UpdateLayeredWindowIndirect), click-through toggling,
                     EnumWindows + DWM frame bounds/cloaking, tray menu, Ctrl+Alt+G, Run key, the loop
tools/               syncassets, mkres, aistatscheck (scan a home folder's AI logs, print totals; -seal/-post)
packaging/README.txt the end-user readme that goes in the zip
```

## How it works on Windows

- One layered window per monitor (`WS_EX_LAYERED | TRANSPARENT | TOOLWINDOW | TOPMOST | NOACTIVATE`), per-monitor
  DPI aware v2 (manifest + `SetProcessDpiAwarenessContext`). `render.Layer` draws straight into the window's DIB
  section and reports the changed rectangle, which goes to `UpdateLayeredWindowIndirect` as `prcDirty`
  (falling back to `UpdateLayeredWindow`).
- The loop wakes with `MsgWaitForMultipleObjectsEx`: 60 Hz while something is dragged, falling or flying (or riding a
  window that's moving), 30 Hz while something walks or the pointer is near one, 15 Hz idle, 8 Hz when all asleep,
  2 Hz hidden. Each tick the pointer is hit-tested against the current frames' alpha; only then does that monitor's
  overlay drop `WS_EX_TRANSPARENT` so a click lands on the Gremlet.
- Windows are read about 10 times a second (positions only: `DWMWA_EXTENDED_FRAME_BOUNDS`, skipping cloaked,
  minimised, tool and click-through windows). Window titles and contents are never read.
- Pace comes from the foreground process's exe name (`sim.ClassifyExe`) and `GetLastInputInfo`.
- Claude Code: every 3 s, "is any `*.jsonl` under `%USERPROFILE%\.claude\projects` modified in the last 20 s".
- AI stats: every 2 minutes, in a goroutine, the logs under `.claude\projects`, `.codex\sessions` (plain `.jsonl`;
  compressed `.jsonl.zst` are skipped) and `%LOCALAPPDATA%\Ollama\server.log` are read from where the last read
  stopped (`%APPDATA%\Gremlets\ai-usage.json`). With a pairing pasted from the clipboard, the `AIStatsNote` is
  sealed (HKDF-SHA256 + AES-GCM, room as additional data) and posted to `ntfy.sh/gremlets-widget-<room>` after a
  change at most every 20 minutes, with a 30-minute heartbeat; the phone's poll already merges every computer's
  note. Checked against the Swift counter on the same 29 days of real logs: identical to the token.
  Heat: Windows gives no temperature without admin rights, so "Warm"/"Hot" come from CPU load (70%/90%).
- A monitor whose foreground window covers it with no caption (a game, a video) hides its overlay.
- Settings and a log live in `%APPDATA%\Gremlets\`. One instance at a time (`Local\Gremlets.SingleInstance`).

## Not done yet

The PC posts through ntfy.sh only (no CloudKit), and doesn't read zstd-compressed Codex logs.
Mixed-DPI setups draw every monitor at the primary monitor's pixel size. No speech bubbles, stacking, tag,
flight between monitors or the Mac's moss on window tops.
