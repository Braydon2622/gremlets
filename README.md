# Gremlets

![Gremlets walking along a strip of moss](docs/images/parade.gif)

Little pixel creatures that live on your Mac desktop, notice what you're up to, and keep a garden growing while
you work.

Your Gremlets react to whatever app is in front: coding, writing, music, a video, a game or nothing at all. They go by
which app it is, not by what you type or what's on screen. Whatever you're doing, they're busy too: watering the moss, mowing the grass,
planting tufts and tending the grove. Nothing ever goes backwards: no streaks to lose, no plants that die while
you're away, no guilt.

Fifty free, one-of-a-kind Gremlets (gentle animals, a few bugs, a tiny dragon, friendly mythical beasts, nature
spirits and guardians). They walk along the Dock, hop onto your windows, ride along when you drag one, nap in piles,
play tag and throw dance parties.

![The Gremlets](docs/images/lineup.png)

<img src="docs/images/home.png" width="320" align="right" alt="The Gremlets Home window">

**Home** (menu bar → *Open Gremlets Home…*, or `gremlet open-home`) is the whole app in one window: what they're up
to today, your Gremlets (add, send home, how close you are), focus, the garden, and the settings. The menu bar itself
only keeps the quick things.

- **It notices, it doesn't watch.** The Gremlets go by which app is in front, read every few seconds. That needs no
  Accessibility or Input Monitoring permission.
- **Your work grows their world.** While you're busy the grass grows faster and they garden harder; every 15 minutes
  feeds the grove.

<br clear="right">

## Their world

- **Moss and grass they look after.** Moss carpets your window tops and creeps along the bottom of the screen from
  both corners, tapering off at the ends, green all year. The Gremlets water it, mow it, trim it when it gets thick,
  plant tufts and climb down hanging strands to snip them. Daisies, mushrooms, berries and dandelions
  come up in it; fireflies drift over it at night.

![The toadstool cottage and the garden shed, by day and by night](docs/images/homes.png)

- **A home in the corner.** A toadstool cottage with a porch, a mailbox, a vegetable patch and a tiny honey skep for
  the bees, or a house hanging under the notch. It grows as the days add up.
- **Always summer.** No seasons and no weather lookup: no location, no network.
- **Little things happen on their own.** Window boxes on mossy shelves, staircases and minecart rails between windows,
  expeditions to a treasure chest on a high window, a sky ferry, kites, meteor showers and lantern festivals. Never
  during focus sessions or calls.
- **Optional: Claude Code.** If you use Claude Code, each project grows a bonsai on its terminal (a branch per session,
  a leaf per edit, a flower per finished task) and a Gremlet tends a garden beside it while Claude works. Setup is in
  `scripts/gremlet-claude-hook`. Without it, everything else still runs on your own work.

  ![A project's bonsai growing session by session](docs/images/bonsai.png)

## Keeping track

- **Wrapped** (`gremlet wrapped`): the month as one poster, with a calendar shaded by each day.
- **Focus** (menu → Focus for 25/50 min): they doze while you work and throw a dance party when the break starts.

## Your AI chats

- **Agents window** (click a hanging house): the Claude chats on your Mac in one list, with what's working, what's done
  and what needs your answer. It reads the chat files Claude keeps on your Mac.
- **One conversation, never a copy.** What you write to a Claude app chat goes into that same chat in Claude, and the
  answer shows in both. For that, Gremlets types your message into the chat's own text box and presses Return, which
  needs Accessibility. It checks that it's the right chat and that the box is empty first. Without the permission it
  copies your words and opens the chat for you to paste.
- **On your iPhone, if you link it:** stats, and the main chat if you turn that on, go through iCloud, encrypted with a
  key only your own devices have.

## Safe to leave running

- They slip off screen whenever an app is using your camera or microphone, so they never show up in a screen share.
  **⌃⌥G** hides or shows them from anywhere.
- After five minutes away they nap and the app slows down; on Low Power Mode the loop is capped at 30 Hz.
- About 1 to 4% CPU with eight Gremlets out on an Apple silicon Mac (see Performance).
- Opt-in only, each behind its own permission: play on your desktop icons (Finder), hop along the Dock, stand on
  buttons and fields in the front app (Accessibility, positions only), send your messages into Claude chats
  (Accessibility), speak a message (Microphone and Speech Recognition), a heads-up before meetings (Calendar).

## Download

Get **Gremlets-macOS-AppleSilicon.zip** from the [latest release](https://github.com/Braydon2622/gremlets/releases/latest)
(macOS 13 or later, Apple silicon), unzip it and drag Gremlets to Applications.

It's signed and notarized by Apple, so it opens normally. Gremlets lives in the menu bar (a little Gremlet peeking out of moss), not the Dock.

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
gremlet status              # who is out and what they're doing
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
    Brain.swift         utility AI: scores candidate actions, picks one by weighted chance
    Overgrowth.swift    moss and grass, and the Gremlets' care of them
    Grove.swift, Merchant.swift, Adventures.swift   the grove, gems, the village, expeditions
    Social.swift, Companion.swift, Presence.swift   friends, focus and bonds, hiding on calls
  Gremlets/           macOS front end
    App.swift           adaptive loop, menu bar, local control channel
    HomeWindow.swift    the Home window: every menu item, in sections
    Overlay.swift       click-through panels, CALayer rendering, per-pixel hit testing
    Wrapped.swift       the monthly poster
  spritegen/          part-based pixel-art generator for the built-in species
```

Details: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). How the features were chosen: [docs/plans/FEATURE-REVIEW.md](docs/plans/FEATURE-REVIEW.md).

**Personal build only.** The Version Two Gremlets (they come with the vinyl figures) and the launch quest list compile only without `PUBLIC_BUILD`, and so do the
test routes that trigger the ambient extras (kite, stairs, cart, chest, expedition, ferry). `scripts/bundle.sh
--public` builds without them and refuses to finish if a private name is left in the app.

**What was cut.** In December 2026 Gremlets was narrowed to one idea, a companion that grows with your own work
([docs/plans/FEATURE-REVIEW.md](docs/plans/FEATURE-REVIEW.md)). The iPhone and Watch apps, widgets, the Workshop, seasons and weather, the Journal, the Windows helper,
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
