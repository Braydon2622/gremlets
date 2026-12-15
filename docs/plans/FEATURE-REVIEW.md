# Feature review, 2026-12-14

> The `archive/` folders named below were kept on the author's Mac and are not in this repository; the cut code is
> in git history before the Workshop commit.

Judged against the chosen direction: **a companion that grows with your own real work** (any craft, counts only, rest
breaks, no punishment, paid once). Nothing has been deleted yet; this is the proposal.

## How it was tested
- All 324 unit tests pass (3 new tonight: grass care, your work grows the grass, tag ends).
- The installed app was driven through ~95 of its local control routes, one after another, with the app checked alive
  after each. No crash, no error in the system log. CPU 4-10 %, 58 MB with nine Gremlets out.
- Routes that send anything off the Mac (phone, relay, friend's Mac, Claude runs, hand-off ship/PR, Discord) were
  NOT fired.
- Window features (lanterns, stairs, carts, sprouts, critters, ferry, notch trips) could not run live: your current
  window layout leaves no free window tops. Their unit tests pass.
- Not checked by eye on your screen (no desktop screenshots). Generated pictures were checked.

## Bugs found and fixed tonight
1. **Tag never ended.** A dodging runner restarted the game for at least 2 more seconds on every landing, so two
   Gremlets could play tag forever (45 of 60 minutes in a test). Now it only runs out the time left. Test added.
2. **Wrapped poster said 0 edits, 0.0 hours.** It read a day log that only counts an edit when a bonsai leaf grows and
   never records time. It now also reads the Claude stats log: December shows 14 edits, 118 tasks, 2.2 h, 5 days.

## Still wrong (not fixed)
- Village snapshot is mostly empty sky (a strip of ground and the hut). Not worth sharing as it is.
- Session recap picks the newest session even when it is 1 minute old with 0 edits.
- Several features never appear with a maximized window (everything needs window tops).

## Verdicts

### Keep (the heart)
| Feature | Why |
|---|---|
| Workshop (one shared dream) | The product now. |
| Desktop pets core: walking, physics, flight, tag, signature moves, cursor play | What people see first. |
| Hide in calls, nap when away, ⌃⌥G hide hotkey | Makes it safe at work. |
| Bond levels | Rewards time together, never goes down. |
| Gardening hobby + Seed Book | The visible "they're busy too" life. Tie seeds to Workshop steps. |
| Moss / grass along the bottom, critters, fireflies, bees | Grows with your work now (new tonight). |
| Toadstool cottage, porch, seasons, hive, pantry, mailbox | Cozy home base; postcards can report your work. |
| Weather | Small, optional, only the city leaves the Mac. |
| Full-screen tidy mode | Needed. |
| Focus timer | Keep the timer; fold its "focused minutes" into the Workshop day. |
| Mac reactions (music, screenshots, battery, bedtime) | Cheap charm, no permissions. |
| Cursor elevator, right-click Ask | Small, fun. |
| `gremlet` command, URL scheme | Tiny, useful for power users. |

### Change
| Feature | Change |
|---|---|
| Focus day streak, snack streak | Remove the streaks: they break "nothing goes down". |
| Wrapped poster | Rebase on the Workshop (minutes per craft, dreams built). Keep as the one share card. |
| Grove, Bonsai per project, Claude buddy shelves | Feed them from the Workshop (your coding time) instead of only Claude hooks, or move to the Claude add-on. |
| Merchant, gems, village buildings | Only Claude tasks pay gems. Pay gems per Workshop step, or cut. |
| Journal + Scrapbook | Merge into one "what we did" page built from the Workshop. |
| Desktop icons / Dock / controls / text | Keep icons. Cut reading text and GIFs (needs Screen Recording: scary for a $10 app). |

### Cut from Gremlets (move to B "While your AI works" on Home Base, or delete)
| Feature | Where |
|---|---|
| Quick Bar, Hand-off desk, Sidekick | B |
| iPhone app remote desk, alerts, evening/overnight reports, phone assistant, Watch, Windows PC link, MCP server | B |
| Chat with a Gremlet (needs your own API key) | B (or cut) |
| Session recap, tree card, forest picture, village snapshot, village page, time-lapse | Cut (Wrapped covers sharing) |
| Back Office | Personal build only (already cut from public) |
| Launch quest board | Personal build only |
| Terrarium iPad, walk onto iPad / friend's Mac, phone web hop | Cut (relay, pairing, little use) |
| Wallet / NFT unlocks | Cut |
| Expeditions, carts, stairs, ferry, kites | Keep as quiet ambient behaviour; no menu items or routes in the public build |

Rough size: the cuts and moves are ~25,000 lines of Mac, iOS, web and script code out of the public app.

## Applied (2026-12-14, late night)
Done: streaks removed, Wrapped on the Workshop, Workshop work feeds the grove and gem digs, Journal and Scrapbook merged, screen text and GIF reading cut, every row of the cut table moved to `archive/B-while-your-ai-works/` or `archive/cut/`, quest list personal-build only.
Also done: the ambient extras' test routes and the ferry menu item are personal-build only; README rewritten. Still open: the phone gate and MCP script stay in `scripts/` until they're taken out of Claude Code's settings (see STATUS.md).
