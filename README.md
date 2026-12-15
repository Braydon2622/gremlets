# Gremlets

![Gremlets walking along a strip of moss](docs/images/parade.gif)

Little pixel creatures that live on your Mac desktop and grow a world with your real work.

While you write, code, draw, study, make music or build things in the apps you choose, your Gremlets work beside
you on one shared dream: a little bridge, then a treehouse, a lighthouse, a hot air balloon, a floating island. Every
minute of real work moves it along. Take a break and they take one too. Nothing ever goes backwards: no streaks to
lose, no plants that die while you're away, no guilt.

Sixty eight one-of-a-kind Gremlets (gentle animals, a few bugs, a tiny dragon, friendly mythical beasts, nature
spirits, old machines that nature reclaimed, and the Version One and Version Two families). They walk along the
Dock, hop onto your windows, ride along when you drag one, nap in piles, play tag and throw dance parties.

![All 68 Gremlets](docs/images/lineup.png)

## The Workshop

- **It counts, it doesn't watch.** Gremlets read the system's running totals of key presses and clicks
  (`CGEventSource`), never the keys themselves, and which app is in front. No Accessibility or Input Monitoring
  permission, nothing leaves your Mac. The Workshop window lists exactly what is stored.
- **You choose what counts.** About 50 common apps are sorted into seven crafts out of the box (writing, coding,
  drawing, studying, music, numbers, making). Add or remove any app in the Workshop window.
- **One dream, built together.** All counted work feeds the same dream in eight steps. The Gremlet nearest your
  pointer when you start sits down beside you and works on it, and shows off each step as it lands.
- **Rest is part of it.** After 50 minutes it suggests a five minute break. Walking away for five minutes counts as one.
- **Your work grows their world.** While you work, the moss and grass grow faster; every 15 minutes of work feeds the
  grove (its plants level up and the Gremlets earn a dig in the mine, where gems pay the travelling merchant for
  lamp posts, a well, a windmill and more for the village).

<img src="docs/images/home.png" width="320" align="right" alt="The Gremlets Home window">

**Home** (menu bar → *Open Gremlets Home…*, ⌘H in the menu, or `gremlet open-home`) is the whole app in one window:
today, your Gremlets (add, send home, how close you are), focus, the grove and garden, and the settings. The menu bar
itself only keeps the quick things: Home, the Workshop, the focus timer, pause, hide and quit.

Menu bar → **Workshop** (⌘W in the menu) opens the window: today's minutes per craft, the dream and its steps, the
apps that count, the daily goal and the rest timer.

<br clear="right">

## Their world

- **Moss and grass they look after.** Moss carpets your window tops and creeps along the bottom of the screen from
  both corners. It dries out unless the Gremlets water it, so they do: they water the grass, mow it, trim it when it
  gets thick, plant tufts and climb down hanging strands to snip them. Daisies, mushrooms, berries and dandelions
  come up in it; fireflies drift over it at night.

![The toadstool cottage and the garden shed, by day and by night](docs/images/homes.png)

- **A home in the corner.** A toadstool cottage with a porch, a mailbox, a vegetable patch and a tiny honey skep for
  the bees, or a house hanging under the notch. It grows as the days add up.
- **Seasons and weather.** Petals in spring, leaves in autumn, snow on the trees and roofs in winter (every tree keeps
  its leaves under the snow). Type your city once (Home → Today → Weather) for real rain, snow and wind from Open-Meteo,
  no account and no location permission.
- **Little things happen on their own.** Window boxes on mossy shelves, staircases and minecart rails between windows,
  expeditions to a treasure chest on a high window, a sky ferry, kites, meteor showers and lantern festivals. Never
  during focus sessions or calls.
- **Optional: Claude Code.** If you use Claude Code, each project grows a bonsai on its terminal (a branch per session,
  a leaf per edit, a flower per finished task) and a Gremlet tends a garden beside it while Claude works. Setup is in
  `scripts/gremlet-claude-hook`. Without it, everything else still runs on your own work.

  ![A project's bonsai growing session by session, through the seasons](docs/images/bonsai.png)

## Keeping track

- **Journal** (Home → Grove & Garden → Open Journal): a page a day with what you worked on, the dream you finished, and a flower the
  Gremlets pressed into it.
- **Wrapped** (Home → Grove → Look… → Save This Month, Wrapped, or `gremlet wrapped`): the month as one poster, hours of your
  own work, the days you showed up, your top craft, dreams built, and a calendar shaded by each day.
- **Focus** (menu → Focus for 25/50 min): they doze while you work and throw a dance party when the break starts.

## Safe to leave running

- They slip off screen whenever an app is using your camera or microphone, so they never show up in a screen share.
  **⌃⌥G** hides or shows them from anywhere.
- After five minutes away they nap and the app slows down; on Low Power Mode the loop is capped at 30 Hz.
- About 1 to 4% CPU with eight Gremlets out on an Apple silicon Mac (see Performance).
- Opt-in only, each behind its own permission: play on your desktop icons (Finder), hop along the Dock, stand on
  buttons and fields in the front app (Accessibility, positions only), a heads-up before meetings (Calendar).

## Download

Get **Gremlets-macOS-AppleSilicon.zip** from the [latest release](https://github.com/Braydon2622/gremlets/releases/latest)
(macOS 13 or later, Apple silicon), unzip it and drag Gremlets to Applications.

The app isn't notarized by Apple yet, so the first time macOS will refuse to open it. Right-click Gremlets → **Open**
→ **Open**. On macOS 15 and later: try to open it once, then System Settings → Privacy & Security → **Open Anyway**.
After that it opens normally. Gremlets lives in the menu bar (a little Gremlet peeking out of moss), not the Dock.

## Run it from source

Requires macOS 13+ and Swift 5.9+ (Xcode or just the Command Line Tools).

```bash
swift run Gremlets                                  # dev run
swift run Gremlets --spawn flurrie,kindlet,dandelet # pick who shows up
scripts/bundle.sh && open build/Gremlets.app        # app bundle (needed for Launch at Login)
scripts/bundle.sh --public                          # the public download: personal-only parts left out
swift test                                          # engine tests, including a simulated soak test
```

`scripts/gremlet` talks to the running app on `127.0.0.1:47920` (every request needs an `X-Gremlets` header, so a
web page can't trigger it). `gremlet help` lists everything; a few favourites:

```bash
gremlet workshop            # today's minutes, the craft you're on, the dream
gremlet say "Done!" 10      # a speech bubble
gremlet focus 50            # start a focus session
gremlet run npm test        # dance if it passes, fall over dizzy if it fails (exit code kept)
gremlet hide                # before presenting; gremlet show brings them back
```

## Drawing your own Gremlets

1. In Aseprite, draw your frames (32×32 matches the built-ins) and add **tags** named `idle`, `walk`, `jump`, `fall`,
   `land`, `sleep`, `react`, `drag`, and optionally `look`, `run`, `crouch`, `fly`, `dizzy`, `yawn`, `wake`, `pet`,
   `dance`, `wave`, `alert`, `special`. Only `idle` is required. Draw the creature **facing right** with its feet on
   the bottom row.
2. **File → Export Sprite Sheet**: Layout *Horizontal Strip*, Output ✔ JSON Data, ✔ Tags. Name them `sheet.png` and
   `sheet.json`.
3. Put both in `~/Library/Application Support/Gremlets/Species/<your-id>/` (Home → Settings → *Open Custom Sprites Folder…*).
4. Optional `species.json`:
   ```json
   { "name": "Glimmet", "element": "spark", "family": "insect", "scale": 3, "walkSpeed": 70,
     "jumpPower": 1.0, "sleepiness": 1.0, "flies": true, "special": "sparkle" }
   ```
5. Restart Gremlets. A folder with the same id as a built-in species replaces it.

## Architecture

```
Sources/
  GremletsCore/       platform-agnostic engine (no AppKit), unit tested
    World.swift         simulation: physics, window riding, flight, stacking, input
    Workshop.swift      crafts, app matching, the shared dream, rest breaks (counts only)
    Brain.swift         utility AI: scores candidate actions, picks one by weighted chance
    Overgrowth.swift    moss and grass, and the Gremlets' care of them
    Grove.swift, Merchant.swift, Adventures.swift   the grove, gems, the village, expeditions
    Social.swift, Companion.swift, Presence.swift   friends, focus and bonds, hiding on calls
  Gremlets/           macOS front end
    App.swift           adaptive loop, menu bar, local control channel
    HomeWindow.swift    the Home window: every menu item, in sections
    WorkshopFeature.swift  the activity meter and the Workshop window
    Overlay.swift       click-through panels, CALayer rendering, per-pixel hit testing
    Journal.swift, Scrapbook.swift, Wrapped.swift   the Journal and the monthly poster
  spritegen/          part-based pixel-art generator for the built-in species
```

Details: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). How the features were chosen: [docs/plans/FEATURE-REVIEW.md](docs/plans/FEATURE-REVIEW.md).

**Personal build only.** The Back Office and the launch quest list compile only without `PUBLIC_BUILD`, and so do the
test routes that trigger the ambient extras (kite, stairs, cart, chest, expedition, ferry). `scripts/bundle.sh
--public` builds without them and refuses to finish if a private name is left in the app.

**What was cut.** In December 2026 Gremlets was narrowed to one idea, a companion that grows with your own work
([docs/plans/FEATURE-REVIEW.md](docs/plans/FEATURE-REVIEW.md)). The iPhone and Watch apps, widgets, the Windows helper,
the web habitat, NFT unlocks and the AI hand-off tools were taken out of this repository; they are still in its git
history before that change.

## Performance

Measured with `GREMLETS_PERF=1` (prints process CPU% every 10 s), release build, Apple silicon:

| Scenario | CPU |
|---|---|
| 3 creatures walking and jumping | 1.6–2.0% |
| 8 creatures (flight, tag, dance parties) | 1.0–3.2% |
| 8 creatures with the full world (moss, grove, home), measured Dec 2026 | about 4% |
| Hidden (on a call or ⌃⌥G) | ~0% |

The loop rate adapts (60 Hz only while something is flying or being dragged, 12 Hz when everyone is idle), window
polling slows down when nobody stands on a window, and sprite layers only update when the frame changes.
