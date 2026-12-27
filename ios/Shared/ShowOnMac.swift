import AppIntents
import Foundation
import GremletsCore

/// "Show on Mac": brings a Claude session's window to the front on the Mac. A button on the widgets and the Live
/// Activity. On the iPhone it sends the Mac a sealed note (the Mac checks every few seconds); in the Mac's desktop
/// widget, which is sandboxed and can't touch other apps' windows, it leaves a note for Gremlets in the shared folder.
struct ShowOnMac: AppIntent {
    static let title: LocalizedStringResource = "Bring Session Forward"   // (no product names in intent text)
    static let isDiscoverable = false

    @Parameter(title: "Session") var session: String

    init() {}
    init(session: String) { self.session = session }

    func perform() async throws -> some IntentResult {
        #if os(macOS)
        if let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: MacWidget.group),
           let data = try? JSONSerialization.data(withJSONObject: ["session": session, "at": Date().timeIntervalSince1970]) {
            try? data.write(to: dir.appendingPathComponent(MacWidget.showFile), options: .atomic)
        }
        #else
        await PhoneSender.send(action: "show", session: session)
        #endif
        return .result()
    }
}
