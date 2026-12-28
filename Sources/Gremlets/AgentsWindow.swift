import AppKit
import SwiftUI
import Carbon.HIToolbox
import GremletsCore

/// "Agents": every AI conversation on this Mac in one window, each looked after by its own Gremlet.
final class AgentsWindow: NSObject, NSWindowDelegate {
    let model: AgentsModel
    private var window: NSWindow?
    private var keys: Any?

    init(model: AgentsModel) { self.model = model; super.init(); model.inUse = { [weak self] in self?.isInUse ?? false } }

#if DEBUG
    /// The test copy stays behind your other windows and never takes the keyboard from you.
    static let backstage = ProcessInfo.processInfo.environment["GREMLETS_BACKSTAGE"] != nil
#else
    static let backstage = false
#endif
    var isOpen: Bool { window?.isVisible == true }
    /// In front, with you in it.
    var isInUse: Bool { Self.backstage ? isOpen : NSApp.isActive && window?.isKeyWindow == true }

    func show(chat id: String? = nil, needsYou: Bool = false) {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 740), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Gremlets"; w.titleVisibility = .hidden; w.titlebarAppearsTransparent = true
            w.backgroundColor = NSColor(Color.paper)
            w.isReleasedWhenClosed = false; w.delegate = self; w.minSize = NSSize(width: 940, height: 520)
            w.contentView = NSHostingView(rootView: AgentsView(m: model))
            w.center(); w.setFrameAutosaveName("agents")
            window = w
            let dress = { [weak self] in guard let self else { return }; self.window?.appearance = self.model.look == "auto" ? nil : NSAppearance(named: self.model.look == "dark" ? .darkAqua : .aqua) }
            model.lookChanged = dress; dress()
        }
        model.isOpen = true
#if DEBUG
        Self.last = self
#endif
        model.ensureLead()
        if let id { model.search = ""; if let c = model.chats.first(where: { $0.id == id }), c.source == .here { model.open(c) } else { model.page = .chats(.all); model.selected = id } }
        else if needsYou, model.team.status.values.allSatisfy(\.asks.isEmpty) && model.asks.isEmpty { model.search = ""; model.page = .chats(.state(.needsYou)) }
        model.tick(force: true)
        // A window like any other while it's open: in the Dock and in ⌘-Tab. Closed, Gremlets is only in the menu bar again.
        let opening = !isOpen
        if Self.backstage { window?.orderBack(nil) } else {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            window?.makeKeyAndOrderFront(nil)
        }
        if model.page == .home { model.talkFocus += 1; DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in if self?.model.page == .home { self?.model.talkFocus += 1 } } }
        // The keys work on the list first; AppKit would put the cursor in the search field, sometimes a moment later.
        if opening {
            for wait in [0, 0.1, 0.3] {
                DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                    guard let self, self.model.isList, self.model.search.isEmpty, self.model.reply.isEmpty, self.model.draft == nil, self.model.palette == nil else { return }
                    self.window?.makeFirstResponder(nil)
                }
            }
        }
        if keys == nil { keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in self?.key(e) == true ? nil : e } }
    }
    func toggle() { if isInUse { window?.close() } else { show() } }

    func windowWillClose(_ n: Notification) {
        model.isOpen = false; model.search = ""; model.palette = nil; model.draft = nil
        if let keys { NSEvent.removeMonitor(keys) }
        keys = nil
        NSApp.setActivationPolicy(.accessory)
    }

    /// Whether the key was used.
    private func key(_ e: NSEvent) -> Bool {
        guard e.window === window, let w = window else { return false }
        let cmd = e.modifierFlags.contains(.command), code = Int(e.keyCode), ch = e.charactersIgnoringModifiers?.lowercased() ?? ""
        if cmd {
            switch ch {
            case "1": model.palette = nil; model.draft = nil; model.page = .home; model.talkFocus += 1; return true
            case "2": model.palette = nil; model.draft = nil; model.search = ""; model.page = .chats(.state(.needsYou)); return true
            case "3": model.palette = nil; model.draft = nil; model.page = .plan; return true
            case "k": model.draft = nil; model.palettePick = 0; model.palette = model.palette == nil ? "" : nil; return true
            case "f": model.searchFocus += 1; return true
            case "n": model.newAgent(); return true
            case "w": w.performClose(nil); return true
            // There's no Edit menu to do these (Gremlets lives in the menu bar).
            case "c": return NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
            case "v": return NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
            case "x": return NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil)
            case "a": return NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
            case "z": return NSApp.sendAction(Selector((e.modifierFlags.contains(.shift) ? "redo:" : "undo:")), to: nil, from: nil)
            default: return false
            }
        }
        if model.palette != nil {
            switch code {
            case kVK_Escape: model.palette = nil; return true
            case kVK_DownArrow: model.palettePick = min(model.palettePick + 1, max(0, model.commands.count - 1)); return true
            case kVK_UpArrow: model.palettePick = max(0, model.palettePick - 1); return true
            default: return false
            }
        }
        if code == kVK_Escape {
            if model.draft != nil { model.draft = nil } else if !model.search.isEmpty { model.search = ""; w.makeFirstResponder(nil) } else { w.makeFirstResponder(nil) }
            return true
        }
        let typing = w.firstResponder is NSTextView
        if model.draft != nil || !model.isList || !e.modifierFlags.intersection([.control, .option]).isEmpty { return false }
        // The arrows walk the results while you're still in the search field.
        if !typing || (!model.search.isEmpty && model.reply.isEmpty) {
            if code == kVK_DownArrow { model.move(1); return true }
            if code == kVK_UpArrow { model.move(-1); return true }
        }
        guard !typing else { return false }
        if let n = Int(ch), n > 0 { model.pick(n - 1); return true }
        let c = model.current
        switch ch {
        case "j": model.move(1)
        case "k": model.move(-1)
        case "w": model.nextWaiting()
        case "n": model.newAgent()
        case "/": model.searchFocus += 1
        case "p": c.map(model.pin)
        case "h": if let c, c.state == .needsYou || c.state == .done { model.handled(c) }
        case "t": if let c, !c.archived { model.tidy(c) }
        case "\r": c.map(model.open)
        default: return false
        }
        return true
    }

#if DEBUG
    static weak var last: AgentsWindow?
    func size(_ w: Double, _ h: Double) { window?.setContentSize(NSSize(width: w, height: h)) }
#endif
#if !PUBLIC_BUILD
    var windowNumber: Int? { window?.windowNumber }
    /// The window as a picture (test runs with made-up conversations).
    func snapshot(to path: String) -> Bool {
        guard let v = window?.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return false }
        v.layoutSubtreeIfNeeded(); v.cacheDisplay(in: v.bounds, to: rep)
        return (try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))) != nil
    }
#endif
}

extension Array {
    /// Any one of them; in the checks always the same one, so their pictures can be compared.
    var pick: Element? {
#if DEBUG
        if AgentsWindow.backstage { return first }
#endif
        return randomElement()
    }
}
