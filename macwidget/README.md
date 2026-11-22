# Gremlets desktop widget (Mac)

A WidgetKit widget for the Mac desktop and Notification Center (macOS 14 Sonoma and later), in small, medium and
large sizes. It shows who's out, what they're doing, and what Claude is up to, with the same pictures as the iPhone
widget (`ios/Shared`).

## How it works
- No pairing and no network: the widget lives inside Gremlets.app (`Contents/PlugIns/GremletsWidget.appex`) on the
  same Mac. Gremlets writes its latest `WidgetSnapshot` to
  `~/Library/Group Containers/3X47URKK6N.com.braydonhart.gremlets/widget-snapshot.json`
  (`Sources/Gremlets/MacWidgetFeed.swift`) and asks WidgetKit to redraw: within 20 seconds of a Claude change,
  at most every 5 minutes for anything else. The file is rewritten at least every 5 minutes; after 40 minutes
  without one the widget draws the Gremlets asleep.
- The widget is sandboxed (WidgetKit requires it) and reads only that one folder. Both sides carry the
  App Group entitlement; the team prefix means a Developer ID signature needs no provisioning profile.

## Build
`scripts/bundle.sh` builds it into the app with `scripts/build-mac-widget.sh`, which needs only the Command Line
Tools (swiftc, one pass per chip), and signs it inside out with `macwidget/GremletsWidget.entitlements`.

## Add it
Right-click the desktop → Edit Widgets… → search "Gremlets" → pick a size.

Ad hoc builds: macOS asks once whether Gremlets may "access data from other apps" (the shared folder). Developer ID
builds, whose team matches the folder's prefix, should not ask.
