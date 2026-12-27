import AppKit
import GremletsCore

// Menu-bar-only app: no Dock icon, no main window.
ArtPreview.runIfRequested()
ArtPreview.exportWidgetArtIfRequested()
ShowcaseRender.runIfRequested()
TextBoxFinder.printIfRequested()
#if DEBUG
// A build straight out of .build shares your files with the installed app: never run beside it. (Test copies have a
// home of their own.)
if DevRun.refuses(bundleID: Bundle.main.bundleIdentifier, ownHome: ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] != nil,
                  installedIsRunning: !NSRunningApplication.runningApplications(withBundleIdentifier: "com.braydonhart.gremlets").isEmpty) {
    print("Gremlets is already running. Quit it first, or start a test copy with a home of its own.")
    exit(1)
}
#endif
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
