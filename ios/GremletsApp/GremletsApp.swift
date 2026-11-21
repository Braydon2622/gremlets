import SwiftUI
import WidgetKit
import GremletsCore

/// The iPhone app: pairs with the Mac (scan the QR code from the Gremlets menu → Add iPhone Widget, or paste the
/// code), previews the widget, and introduces the Gremlets. The widget itself does the rest.
@main
struct GremletsApp: App {
    @StateObject private var model = PhoneModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .onOpenURL { model.open($0) }
        }
    }
}

@MainActor
final class PhoneModel: ObservableObject {
    @Published private(set) var pairing: WidgetPairing? = WidgetStore.pairing
    @Published private(set) var snapshot: WidgetSnapshot? = WidgetStore.lastSnapshot
    @Published private(set) var loading = false
    @Published var message: String?

    var state: SceneState { SceneState(pairing: pairing, snapshot: snapshot, now: .now) }

    /// A scanned `gremlets://widget?room=…#k=…` link (or `gremlets://open` from tapping the widget).
    func open(_ url: URL) {
        guard url.host == "widget" else { Task { await refresh() }; return }
        pair(url.absoluteString)
    }

    func pair(_ text: String) {
        guard let p = WidgetPairing(link: text) else {
            message = "That doesn't look like a Gremlets widget code. On the Mac: Gremlets menu → Add iPhone Widget."
            return
        }
        WidgetStore.save(p)
        pairing = p
        snapshot = nil
        message = "Paired with your Mac."
        Task { await refresh() }
    }

    func unpair() {
        WidgetStore.forget()
        pairing = nil
        snapshot = nil
        message = nil
    }

    func refresh() async {
        guard pairing != nil else { return }
        loading = true
        snapshot = await WidgetStore.fetch()
        loading = false
        WidgetCenter.shared.reloadAllTimelines()
    }
}
