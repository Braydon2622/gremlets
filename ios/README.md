# Gremlets for iPhone: the widget

The official Gremlets widget: which Gremlets are out on your Mac, what they're doing, and what Claude is up to
(thinking / needs you / done, and how many tasks finished today). Home Screen (small, medium, large), Lock Screen
(circular, rectangular, inline) and StandBy. The sky follows the phone's clock (dawn, day, dusk, night); when the
Mac goes quiet for 40 minutes the Gremlets curl up asleep.

## How it works
- The Mac (Gremlets menu → **Add iPhone Widget…**) makes a private room + secret and shows a QR code at
  `127.0.0.1:<port>/widget`. The code is `gremlets://widget?room=…#k=…`; the iPhone Camera opens it in the app.
- While paired, the Mac posts a small sealed `widget` note to ntfy.sh (`Sources/Gremlets/WidgetLink.swift`):
  when the scene changes (at most every 10 min), when Claude's state changes (at most every 30 s) and every 15 min
  as a heartbeat. Roughly a hundred notes on a busy day.
- The widget polls `ntfy.sh/<topic>/json?poll=1&since=12h`, opens the newest note and draws it. No server, no push.
  iOS decides how often a widget refreshes (about every 15 to 60 minutes); opening the app refreshes it now.
- Notes are AES-GCM sealed with the Terrarium's `NoteSeal` (shared code in `Sources/GremletsCore/WidgetNote.swift`).
  The secret lives in the iPhone Keychain, shared with the widget through the App Group.

## Layout
- `GremletsApp/`: the app (pairing, live preview, all the species).
- `GremletsWidget/`: the WidgetKit extension.
- `Shared/`: used by both: `WidgetStore` (pairing, fetch, cache), `SpriteBook` (cuts frames out of the sprite
  sheets), `GremletScene` (every widget size), `Sprites/` (copied from `Species/`).
- Both targets link `GremletsCore` from the Swift package at the repo root.

## Build and run
1. Install Xcode from the App Store, then `sudo xcode-select -s /Applications/Xcode.app`.
2. Open `ios/Gremlets.xcodeproj`. For **both** targets, Signing & Capabilities → pick your team.
   Bundle ids: `com.braydonhart.gremlets.ios` and `.ios.widget`; App Group `group.com.braydonhart.gremlets`
   (Xcode registers these on your developer account the first time).
3. Run the **Gremlets** scheme on a simulator or your iPhone, then add the widget from the Home Screen.

## Maintenance
- New or changed art: `ios/scripts/sync-sprites.sh`.
- Added or removed a Swift file under `ios/`: `python3 ios/scripts/make-project.py` rewrites the project file.
- New app icon: `swift ios/scripts/make-icon.swift Species/<id>/sheet.png ios/GremletsApp/Assets.xcassets/AppIcon.appiconset/icon-1024.png`.

## Alerts, the Live Activity and instant widget updates

The Mac pushes to the phone itself, straight to Apple, signed with the developer's APNs key
(`Sources/Gremlets/PushLink.swift`). No server of ours is involved.

- **Alerts:** "Claude needs you" (time-sensitive) and "Claude is done", with a **Show on Mac** action. By default
  they only go out when the Mac has been idle for two minutes; the Gremlets menu → iPhone Widget can change that.
- **Live Activity** (`GremletsWidget/ClaudeLiveActivity.swift`): the Mac starts it with a push-to-start token when
  Claude starts working, updates it on every change, and ends it when everything's done.
- **Widget:** after posting a note, the Mac sends the widget a `content-changed` push (iOS 26 widget push), so it
  redraws within seconds.

The phone sends its tokens (device, push-to-start, activity, widget) and its taps back as sealed `PhoneNote`s on
the room's `gremlets-phone-<room>` ntfy channel; the Mac checks it every 8 seconds.

The key lives at `~/Library/Application Support/Gremlets/Push/AuthKey_<KEYID>.p8` (team ID from `team.txt` there,
default 3X47URKK6N). Without it everything else works; the phone just isn't buzzed. Builds from Xcode get pushes
from Apple's sandbox; the Mac works out which environment a token belongs to by itself.
