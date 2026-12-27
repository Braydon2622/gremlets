import AppKit
import GremletsCore

/// Everything the app can do, as plain menu items, built fresh each time (App.swift `menuParts()`). The menu bar shows
/// a few of them; the Home window shows all of them, in sections.
/// The AI stats card's numbers (AIStatsFeed.swift).
struct AIHomeStats {
    var ready: Bool
    var todayTokens: Int
    var todayWorking: Double
    var todayPrompts: Int
    var lifetimeTokens: Int
    var streak: Int
    var skippedCompressed: Int

    /// Plain lines, for the menu bar.
    var lines: [String] {
        guard ready else { return ["Reading your AI tools' logs for the first time…"] }
        var out = ["Today: \(flexNumber(todayTokens)) tokens · \(todayPrompts) prompts · \(flexDuration(todayWorking)) working",
                   "Lifetime: \(flexNumber(lifetimeTokens)) tokens" + (streak > 0 ? " · \(streak)-day streak" : "")]
        if skippedCompressed > 0 { out.append(Self.zstdHint(skippedCompressed)) }
        return out
    }

    static func zstdHint(_ n: Int) -> String {
        "\(n) older Codex log\(n == 1 ? " is" : "s are") compressed: install zstd (brew install zstd) to count \(n == 1 ? "it" : "them")."
    }
}

struct MenuParts {
    var header: NSMenuItem?
    var postcard: NSMenuItem?
    /// Every AI conversation (AgentsWindow.swift).
    var agents: NSMenuItem?
    var workshop: NSMenuItem?
    var rest: NSMenuItem?
    var made: NSMenuItem?
    var add: NSMenuItem?
    var sendOne: NSMenuItem?
    var sendAll: NSMenuItem?
    var roster: NSMenuItem?
    /// The two Gremlets closest to each other.
    var friends: String?
    var focus = NSMenu()
    var focusTitle = "Focus Timer"
    var grove: NSMenuItem?
    var bonsai: NSMenuItem?
    var seedBook: NSMenuItem?
    var wish: NSMenuItem?
    var grownToday: NSMenuItem?
    /// What grows next, in plain words (World.comingUp).
    var comingUp: [String] = []
    var dayFlower = ""
    /// Gremlets are on (not off, not hidden).
    var isOn = true, isHidden = false
    /// "Add iPhone Widget…", or (paired) the iPhone's settings as a submenu.
    var iPhone: NSMenuItem?
    /// AI usage on this Mac ("Strava for AI"), and the chat-export import.
    var ai: AIHomeStats?
    var importAI: NSMenuItem?
    var settings = NSMenu()
    var cli: NSMenuItem?
    var folder: NSMenuItem?
    var pause: NSMenuItem?
    var hide: NSMenuItem?
    var quit: NSMenuItem?
}

/// "Home": the whole app in one light, leafy window, so nothing hides three submenus deep. Today, your Gremlets,
/// focus, the garden, and (folded away) the settings: each a soft white card on warm paper, with a little pixel plant.
/// Every button runs the same action its menu item does, so the window and the menu can't drift apart. Refreshes every
/// few seconds while open (only when something changed), nothing while it's closed.
final class HomeWindow: NSObject, NSWindowDelegate {
    private let build: () -> MenuParts
    private var window: NSWindow?
    private let stack = NSStackView()
    private var scroll: NSScrollView?
    private var timer: Timer?
    private var lastSignature = ""
    private var settingsOpen = false
    /// The menu items behind the buttons on screen (kept alive while they're showing).
    private var actions: [ItemAction] = []

    init(build: @escaping () -> MenuParts) { self.build = build }

    var isOpen: Bool { window?.isVisible == true }

    /// `beside`: next to the hanging house you clicked (global points). `settings`: straight to them.
    func show(beside house: NSRect? = nil, settings: Bool = false) {
        if settings { settingsOpen = true }
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 430, height: 720), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            w.title = "Gremlets"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.appearance = NSAppearance(named: .aqua)   // always light and airy, even in dark mode
            w.backgroundColor = Leafy.paper
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.minSize = NSSize(width: 380, height: 360)
            stack.orientation = .vertical; stack.alignment = .centerX; stack.spacing = 14
            stack.edgeInsets = NSEdgeInsets(top: 40, left: 22, bottom: 26, right: 22)
            let sc = NSScrollView(); sc.hasVerticalScroller = true; sc.drawsBackground = false; sc.autohidesScrollers = true
            let flip = HomeFlippedView(); flip.translatesAutoresizingMaskIntoConstraints = false
            stack.translatesAutoresizingMaskIntoConstraints = false
            flip.addSubview(stack)
            sc.documentView = flip
            w.contentView = sc
            NSLayoutConstraint.activate([
                flip.widthAnchor.constraint(equalTo: sc.contentView.widthAnchor),
                stack.topAnchor.constraint(equalTo: flip.topAnchor), stack.leadingAnchor.constraint(equalTo: flip.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: flip.trailingAnchor), stack.bottomAnchor.constraint(equalTo: flip.bottomAnchor),
            ])
            w.center()
            window = w; scroll = sc
        }
        if let house, let w = window, !w.isVisible, let scr = NSScreen.screens.first(where: { $0.frame.intersects(house) }) {
            // Next to the house, on whichever side there's room, its top level with the roof.
            let v = scr.visibleFrame, s = w.frame.size
            let x = house.maxX + 14 + s.width <= v.maxX ? house.maxX + 14 : max(v.minX + 8, house.minX - 14 - s.width)
            w.setFrame(NSRect(x: x, y: max(v.minY + 8, min(house.maxY, v.maxY - 8) - min(s.height, v.height - 16)), width: s.width, height: min(s.height, v.height - 16)), display: false)
        }
        reload(force: true)
        if settings { scrollToSettings() }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.reload() }
    }

    func windowWillClose(_ notification: Notification) { timer?.invalidate(); timer = nil }

    /// Rebuild the contents (only if anything on it changed, unless forced), keeping the scroll position.
    func reload(force: Bool = false) {
        guard window != nil else { return }
        let parts = build()
        let sig = signature(parts) + "\(settingsOpen)"
        guard force || sig != lastSignature else { return }
        lastSignature = sig
        let y = scroll?.contentView.bounds.origin.y ?? 0
        for v in stack.arrangedSubviews { stack.removeArrangedSubview(v); v.removeFromSuperview() }
        actions.removeAll()
        fill(parts)
        stack.layoutSubtreeIfNeeded()
        scroll?.contentView.scroll(to: NSPoint(x: 0, y: y))
        scroll.map { $0.reflectScrolledClipView($0.contentView) }
    }

    /// A picture of the window's own contents (for checking the layout without capturing the screen). `settings`
    /// unfolds the settings card first.
    func snapshot(to path: String, settings: Bool = false) -> Bool {
        if settings, !settingsOpen { settingsOpen = true; reload(force: true) }
        guard let v = scroll?.documentView ?? window?.contentView else { return false }
        v.layoutSubtreeIfNeeded()
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return false }
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ctx
            Leafy.paper.setFill(); v.bounds.fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        v.cacheDisplay(in: v.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: URL(fileURLWithPath: path))) != nil
    }

    // MARK: The cards

    private var cardWidth: CGFloat { (window?.contentView?.bounds.width ?? 430) - 44 }

    private func fill(_ p: MenuParts) {
        // The greeting: who's out, and how the moss is.
        let hour = Calendar.current.component(.hour, from: Date())
        let hello = hour < 5 ? "Good night" : hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening"
        let status = (p.header?.title ?? "").replacingOccurrences(of: "Gremlets: ", with: "")
        let top = NSStackView(views: [pixel(Leafy.sprout, 3), vstack([text(hello, size: 22, weight: .semibold, color: Leafy.moss), text(status, size: 13, color: Leafy.soft)], spacing: 2)])
        top.orientation = .horizontal; top.spacing = 12; top.alignment = .centerY
        stack.addArrangedSubview(top)
        top.widthAnchor.constraint(equalToConstant: cardWidth).isActive = true
        // On or off, hide, settings: what you came for, right at the top.
        if let pw = p.pause {
            let sw = LeafSwitch(); sw.state = p.isOn ? .on : .off
            sw.target = action(pw); sw.action = #selector(ItemAction.fire)
            sw.setAccessibilityLabel("Gremlets on or off")
            let spacer = NSView(); spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
            let row = hstack([vstack([text(p.isHidden ? "Hidden" : p.isOn ? "Gremlets are on" : "Gremlets are off", size: 15, weight: .semibold, color: Leafy.ink),
                                      text(p.isHidden ? "Houses and all. Show brings them back." : p.isOn ? "Click a hanging house any time to open this." : "Only the hanging houses stay, lights out.", size: 11, color: Leafy.soft)], spacing: 2), spacer, sw])
            row.widthAnchor.constraint(equalToConstant: cardWidth - 32).isActive = true
            let settings = PillButton(title: "Settings", primary: false); settings.target = self; settings.action = #selector(openSettings)
            let buttons = hstack([p.hide.map { pill($0, title: p.isHidden ? "Show everything" : "Hide everything") }, settings].compactMap { $0 })
            var views: [NSView] = [row, buttons]
            if !p.isHidden { views.append(text("Hiding takes the houses too. Get it all back with ⌃⌥G or from the menu bar.", size: 11, color: Leafy.soft)) }
            plainCard(views)
        }
        if let a = p.agents { card("Agents", Leafy.clover, [text("Every AI conversation on this Mac, each with its own Gremlet: who needs you, who's working, what's finished.", size: 12, color: Leafy.soft), pill(a, title: a.title.replacingOccurrences(of: "Agents…", with: "Open Agents"), primary: true)]) }
        if let pc = p.postcard { add(pill(pc, title: pc.title, primary: true)) }

        // Today: the work, and the weather.
        var today: [NSView] = []
        if let w = p.workshop {
            today.append(text(w.title, size: 15, color: Leafy.ink))
            today.append(text("They notice what you're up to (only which app is in front) and keep the plants and grass growing all day.", size: 12, color: Leafy.soft))
        }
        if let m = p.made { today.append(text(m.title, size: 12, color: Leafy.soft)) }
        card("Today", Leafy.sun, today)

        // Your Gremlets: a little row of friends.
        var mine: [NSView] = []
        let friends = (p.roster?.submenu?.items ?? []).filter { $0.submenu != nil }
        if friends.isEmpty {
            mine.append(text("No one's out yet. Add a Gremlet and they'll drop onto your screen.", size: 13, color: Leafy.soft))
        } else {
            var row: [NSView] = []
            for it in friends {
                let parts = it.title.components(separatedBy: "   ")
                let name = parts.first ?? it.title
                let hearts = parts.count > 1 ? parts[1].components(separatedBy: "  ").first ?? "" : ""
                let img = NSImageView(image: it.image ?? NSImage())
                img.imageScaling = .scaleProportionallyUpOrDown
                img.widthAnchor.constraint(equalToConstant: 40).isActive = true; img.heightAnchor.constraint(equalToConstant: 40).isActive = true
                let tile = vstack([img, text(name, size: 12, weight: .medium, color: Leafy.ink, center: true), text(hearts, size: 10, color: Leafy.berry, center: true)], spacing: 3, align: .centerX)
                tile.toolTip = it.submenu?.items.map(\.title).joined(separator: "\n")
                tile.widthAnchor.constraint(equalToConstant: 76).isActive = true
                row.append(tile)
                if row.count == 4 { mine.append(hstack(row, spacing: 6)); row = [] }
            }
            if !row.isEmpty { mine.append(hstack(row, spacing: 6)) }
            if let best = p.friends { mine.append(text(best, size: 12, weight: .medium, color: Leafy.ink)) }
            mine.append(text("Rub your pointer over one to pet it.", size: 11, color: Leafy.soft))
        }
        if !friends.isEmpty, let snack = p.focus.items.first(where: { $0.title.hasPrefix("🍓") }) {
            mine.append(snack.title == "🍓 Snack given today" ? chip(friendly(snack.title)) : pill(snack, title: friendly(snack.title)))
        }
        mine.append(hstack([p.add.map { pill($0, title: "Add a Gremlet", primary: true, menu: true) }, p.sendOne.map { pill($0, title: "Send one home", menu: true) }].compactMap { $0 }))
        card("Your Gremlets", Leafy.clover, mine)

        // The garden: what grows next, and three numbers you can open.
        var garden: [NSView] = []
        for (i, line) in p.comingUp.enumerated() { garden.append(text(line, size: i == 0 ? 15 : 12, color: i == 0 ? Leafy.ink : Leafy.soft)) }
        if p.comingUp.contains(where: { $0.contains(" task") }) { garden.append(text("15 minutes of your work counts as a task, and so does each one an AI finishes.", size: 11, color: Leafy.soft)) }
        let tiles = [p.grove.map { (it: $0, value: number(in: $0.title), label: "corner plants") },
                     p.bonsai.map { (it: $0, value: number(in: $0.title), label: "bonsai trees") },
                     p.seedBook.map { (it: $0, value: fraction(in: $0.title), label: "seeds found") }].compactMap { $0 }
        if !tiles.isEmpty { garden.append(hstack(tiles.map { tile($0.it, value: $0.value, label: $0.label) }, spacing: 8)) }
        garden.append(text(p.dayFlower, size: 12, color: Leafy.soft))
        for it in [p.wish, p.grownToday].compactMap({ $0 }) { garden.append(text(it.title, size: 12, color: Leafy.soft)) }
        card("Garden", Leafy.tree, garden)

        // AI stats: every AI on this Mac, today and all time.
        if let a = p.ai {
            var ai: [NSView] = []
            if !a.ready {
                ai.append(text("Counting what your AI tools did (Claude Code, Codex, Gemini CLI, Ollama, LM Studio). The first look takes about half a minute.", size: 12, color: Leafy.soft))
            } else if a.lifetimeTokens == 0 && a.todayPrompts == 0 {
                ai.append(text("No AI use found on this Mac yet. Claude Code, Codex, Gemini CLI, Ollama and LM Studio are counted as you use them. For ChatGPT, Claude.ai, Grok or Gemini, import your chat history below.", size: 12, color: Leafy.soft))
            } else {
                ai.append(hstack([stat(flexNumber(a.todayTokens), "tokens today"), stat(flexDuration(a.todayWorking), "working"),
                                  stat("\(a.todayPrompts)", "prompts")], spacing: 8))
                ai.append(hstack([stat(flexNumber(a.lifetimeTokens), "lifetime tokens"), stat(a.streak > 0 ? "\(a.streak) days" : "–", "streak")], spacing: 8))
            }
            if a.skippedCompressed > 0 { ai.append(text(AIHomeStats.zstdHint(a.skippedCompressed), size: 11, color: Leafy.berry)) }
            if let imp = p.importAI { ai.append(link(imp, title: "Import a chat export (ChatGPT, Claude, Grok, Gemini)…")) }
            // Not linked to a phone yet: the way in, right where the stats are.
            if let ph = p.iPhone, ph.submenu == nil, ph.action != nil {
                ai.append(text("See these on your iPhone: get Gremlets from the App Store, tap Copy Code, then:", size: 12, color: Leafy.soft))
                ai.append(link(ph, title: "Connect iPhone…"))
            }
            card("AI stats", Leafy.sprout, ai)
        }

        // Focus: two buttons, the garden it grows, and the daily care.
        var focus: [NSView] = [], main: [NSView] = [], care: [NSView] = [], info: [String] = []
        for it in p.focus.items where !it.isSeparatorItem && !it.title.hasPrefix("🍓") {   // (the snack's with your Gremlets)
            let isCare = it.title.hasPrefix("💧")
            if it.action == nil || !it.isEnabled {
                if isCare { care.append(chip(friendly(it.title))) } else { info.append(friendly(it.title)) }
            } else if isCare { care.append(pill(it, title: friendly(it.title))) }
            else { main.append(pill(it, title: friendly(it.title), primary: true)) }
        }
        if p.focusTitle != "Focus Timer" { focus.append(text(p.focusTitle.replacingOccurrences(of: "Focus Timer · ", with: ""), size: 15, color: Leafy.ink)) }
        else { focus.append(text("Pick a length. They doze while you work, then dance on the break.", size: 13, color: Leafy.soft)) }
        if !main.isEmpty { focus.append(hstack(main)) }
        for line in info { focus.append(text(line, size: 12, color: Leafy.soft)) }
        if !care.isEmpty { focus.append(hstack(care)) }
        card("Focus", Leafy.pot, focus)

        // Settings, folded away until you want them.
        var set: [NSView] = []
        if settingsOpen {
            if let ph = p.iPhone {
                let spacer = NSView(); spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
                let row = ph.submenu == nil
                    ? hstack([text("iPhone", size: 13, color: Leafy.ink), spacer, link(ph, title: ph.title)])
                    : hstack([text("iPhone · paired", size: 13, color: Leafy.ink), spacer, link(ph, title: "Alerts and remote", menu: true)])
                row.toolTip = ph.toolTip
                row.widthAnchor.constraint(equalToConstant: cardWidth - 32).isActive = true
                set.append(row)
            }
            for it in p.settings.items where !it.isSeparatorItem {
                if !it.isEnabled || it.action == nil {
                    let t = it.title.trimmingCharacters(in: .whitespaces)
                    set.append(text(t.hasPrefix("⚠︎") ? t : t, size: 11, weight: t.hasPrefix("⚠︎") ? .regular : .semibold, color: t.hasPrefix("⚠︎") ? Leafy.berry : Leafy.soft))
                    continue
                }
                set.append(toggle(it))
            }
            set.append(hstack([p.cli.map { link($0, title: "Copy terminal setup") }, p.folder.map { link($0, title: "Custom sprites folder") }].compactMap { $0 }))
        }
        card("Settings", Leafy.can, set, fold: true)

        // Quit: a quiet link at the bottom.
        let foot = hstack([p.quit].compactMap { $0 }.map { link($0, title: $0.title) }, spacing: 18)
        stack.addArrangedSubview(foot)
    }

    /// A big number over a small label (the AI stats card).
    private func stat(_ value: String, _ label: String) -> NSView {
        let v = vstack([text(value, size: 18, weight: .semibold, color: Leafy.moss), text(label, size: 10, color: Leafy.soft)], spacing: 1)
        v.widthAnchor.constraint(equalToConstant: (cardWidth - 48) / 3).isActive = true
        return v
    }

    /// Shorter words for the buttons.
    private func friendly(_ t: String) -> String {
        switch t {
        case "Focus for 25 min": return "25 min"
        case "Focus for 50 min": return "50 min"
        case "Stop Focus Timer": return "Stop"
        case "💧 Water the Focus Garden": return "Water the garden"
        case "💧 Watered today": return "Watered today ✓"
        case "🍓 Give the Gremlets a snack": return "Give a snack"
        case "🍓 Snack given today": return "Snack given ✓"
        default: return t.replacingOccurrences(of: "🌱 ", with: "")
        }
    }

    private func number(in s: String) -> String { s.split(separator: " ").first { Int($0) != nil }.map(String.init) ?? "0" }
    private func fraction(in s: String) -> String {
        guard let a = s.firstIndex(of: "("), let b = s.firstIndex(of: ")"), a < b else { return "" }
        return String(s[s.index(after: a)..<b])
    }

    /// A white card with a pixel plant and a title. `fold`: the title is a button that opens and closes it.
    private func card(_ title: String, _ icon: PixelIcon, _ views: [NSView], fold: Bool = false) {
        let titleRow: NSView
        if fold {
            let b = HoverButton(title: "", target: self, action: #selector(toggleSettings))
            b.isBordered = false
            b.attributedTitle = NSAttributedString(string: title + (settingsOpen ? "  ▴" : "  ▾"), attributes: [.font: Leafy.font(15, .semibold), .foregroundColor: Leafy.moss])
            titleRow = hstack([pixel(icon, 2), b])
        } else {
            titleRow = hstack([pixel(icon, 2), text(title, size: 15, weight: .semibold, color: Leafy.moss)])
        }
        plainCard([titleRow] + views)
        if fold { settingsCard = stack.arrangedSubviews.last }
    }

    private func plainCard(_ views: [NSView]) {
        let inner = vstack(views, spacing: 10)
        inner.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 16, right: 16)
        let box = CardView()
        inner.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(inner)
        NSLayoutConstraint.activate([
            inner.topAnchor.constraint(equalTo: box.topAnchor), inner.bottomAnchor.constraint(equalTo: box.bottomAnchor),
            inner.leadingAnchor.constraint(equalTo: box.leadingAnchor), inner.trailingAnchor.constraint(equalTo: box.trailingAnchor),
        ])
        add(box)
    }

    private weak var settingsCard: NSView?
    @objc private func openSettings() { settingsOpen = true; reload(force: true); scrollToSettings() }
    private func scrollToSettings() {
        guard let c = settingsCard, let sc = scroll else { return }
        stack.superview?.layoutSubtreeIfNeeded()
        let y = min(max(0, c.frame.minY - 12), max(0, (sc.documentView?.frame.height ?? 0) - sc.contentView.bounds.height))
        sc.contentView.scroll(to: NSPoint(x: 0, y: y)); sc.reflectScrolledClipView(sc.contentView)
    }
    @objc private func toggleSettings() { settingsOpen.toggle(); reload(force: true) }

    private func add(_ v: NSView) {
        stack.addArrangedSubview(v)
        v.widthAnchor.constraint(equalToConstant: cardWidth).isActive = true
    }

    // MARK: Pieces

    private func text(_ s: String, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor, center: Bool = false) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: s)
        l.font = Leafy.font(size, weight)
        l.textColor = color
        l.preferredMaxLayoutWidth = center ? 76 : cardWidth - 40
        if center { l.alignment = .center }
        return l
    }

    private func vstack(_ v: [NSView], spacing: CGFloat, align: NSLayoutConstraint.Attribute = .leading) -> NSStackView {
        let s = NSStackView(views: v); s.orientation = .vertical; s.alignment = align; s.spacing = spacing
        return s
    }

    private func hstack(_ v: [NSView], spacing: CGFloat = 8) -> NSStackView {
        let s = NSStackView(views: v); s.orientation = .horizontal; s.spacing = spacing; s.alignment = .centerY
        return s
    }

    private func pixel(_ icon: PixelIcon, _ scale: CGFloat) -> NSImageView {
        let img = icon.image
        let v = NSImageView(image: NSImage(cgImage: img, size: NSSize(width: CGFloat(img.width) * scale, height: CGFloat(img.height) * scale)))
        v.imageScaling = .scaleNone
        return v
    }

    private func action(_ item: NSMenuItem) -> ItemAction {
        let a = ItemAction(item) { [weak self] in self?.reload(force: true) }
        actions.append(a)
        return a
    }

    /// A soft rounded button (`primary`: the leafy green one). `menu`: opens the item's list under itself.
    private func pill(_ item: NSMenuItem, title: String, primary: Bool = false, menu: Bool = false) -> NSButton {
        let a = action(item)
        let b = PillButton(title: title + (menu ? "  ▾" : ""), primary: primary)
        b.target = a; b.action = menu ? #selector(ItemAction.pop(_:)) : #selector(ItemAction.fire)
        b.toolTip = item.toolTip
        b.isEnabled = menu ? item.submenu != nil : (item.isEnabled && item.action != nil)
        return b
    }

    /// Something already done today: a quiet, unclickable chip.
    private func chip(_ title: String) -> NSView {
        let b = PillButton(title: title, primary: false)
        b.isEnabled = false
        return b
    }

    /// A plain green text link.
    private func link(_ item: NSMenuItem, title: String, menu: Bool = false) -> NSButton {
        let a = action(item)
        let b = HoverButton(title: "", target: a, action: menu ? #selector(ItemAction.pop(_:)) : #selector(ItemAction.fire))
        b.isBordered = false
        b.attributedTitle = NSAttributedString(string: title, attributes: [.font: Leafy.font(12, .medium), .foregroundColor: Leafy.leafDark])
        b.toolTip = item.toolTip
        return b
    }

    /// A number tile (the grove, the bonsai, the seed book) that opens its list.
    private func tile(_ item: NSMenuItem, value: String, label: String) -> NSButton {
        let a = action(item)
        let b = TileButton(value: value, label: label)
        b.target = a; b.action = #selector(ItemAction.pop(_:))
        b.toolTip = item.title
        return b
    }

    /// A setting: its name, and a switch.
    private func toggle(_ item: NSMenuItem) -> NSView {
        let a = action(item)
        let sw = LeafSwitch()
        sw.state = item.state
        sw.target = a; sw.action = #selector(ItemAction.fire)
        let name = item.title.replacingOccurrences(of: " · allow in System Settings", with: "")
        let label = text(name, size: 13, color: Leafy.ink)
        label.toolTip = item.toolTip
        let spacer = NSView(); spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = hstack([label, spacer, sw])
        row.widthAnchor.constraint(equalToConstant: cardWidth - 32).isActive = true
        if item.title.contains("allow in System Settings") {
            return vstack([row, text("Needs your OK in System Settings › Privacy & Security", size: 11, color: Leafy.soft)], spacing: 2)
        }
        return row
    }

    private func signature(_ p: MenuParts) -> String {
        func walk(_ items: [NSMenuItem]) -> String { items.map { "\($0.title)|\($0.state.rawValue)|\($0.isEnabled)|" + ($0.submenu.map { walk($0.items) } ?? "") }.joined(separator: ";") }
        let tops = [p.header, p.agents, p.postcard, p.workshop, p.rest, p.made, p.add, p.sendOne, p.sendAll, p.roster, p.grove, p.bonsai, p.seedBook,
                    p.wish, p.grownToday, p.iPhone, p.importAI, p.cli, p.folder, p.pause, p.hide].compactMap { $0 }
        return walk(tops) + p.comingUp.joined() + p.dayFlower + (p.friends ?? "") + (p.ai?.lines.joined() ?? "") + p.focusTitle + walk(p.focus.items) + walk(p.settings.items)
    }
}

// MARK: The look

/// Home's colours and type: warm paper, white cards, moss and leaf greens, a berry red for hearts.
enum Leafy {
    static let paper = NSColor(srgbRed: 0.980, green: 0.973, blue: 0.937, alpha: 1)     // #FAF8EF
    static let card = NSColor.white
    static let edge = NSColor(srgbRed: 0.878, green: 0.918, blue: 0.835, alpha: 1)      // #E0EAD5
    static let moss = NSColor(srgbRed: 0.247, green: 0.420, blue: 0.204, alpha: 1)      // #3F6B34
    static let leaf = NSColor(srgbRed: 0.424, green: 0.659, blue: 0.290, alpha: 1)      // #6CA84A
    static let leafDark = NSColor(srgbRed: 0.306, green: 0.541, blue: 0.227, alpha: 1)  // #4E8A3A
    static let mint = NSColor(srgbRed: 0.918, green: 0.957, blue: 0.886, alpha: 1)      // #EAF4E2
    static let ink = NSColor(srgbRed: 0.212, green: 0.243, blue: 0.196, alpha: 1)       // #363E32
    static let soft = NSColor(srgbRed: 0.478, green: 0.522, blue: 0.451, alpha: 1)      // #7A8573
    static let berry = NSColor(srgbRed: 0.851, green: 0.384, blue: 0.408, alpha: 1)     // #D96268

    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        return base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? base
    }

    static let sprout = PixelIcon { cv in
        // A seedling in a little clay pot.
        cv.rect(3, 0, 8, 4, 0xC97B4A); cv.hspan(2, 11, 4, 0xD98E5C); cv.hspan(2, 11, 5, 0xB86A3C); cv.hspan(4, 9, 1, 0xB86A3C)
        cv.vspan(7, 6, 10, 0x5E9E46)
        cv.blob(4.6, 10.4, 2.6, 1.4, base: 0x8BD66A, light: 0xB6E89A); cv.blob(9.6, 12.2, 2.6, 1.4, base: 0x6CC04A, light: 0x9AD06A)
    }
    static let sun = PixelIcon { cv in
        cv.blob(6.5, 6.5, 3.2, 3.2, base: 0xFFD36B, light: 0xFFF0B8, shade: 0xF0B040)
        for (x, y) in [(6, 0), (7, 0), (6, 13), (7, 13), (0, 6), (0, 7), (13, 6), (13, 7), (2, 2), (11, 11), (2, 11), (11, 2)] { cv.set(x, y, 0xF0B040) }
    }
    static let clover = PixelIcon { cv in
        cv.vspan(7, 0, 5, 0x4F9A3E)
        for (cx, cy) in [(4.5, 8.5), (9.5, 8.5), (7.0, 11.5)] { cv.blob(cx, cy, 2.4, 2.2, base: 0x6CC04A, light: 0x9AD06A, shade: 0x4F9A3E) }
    }
    static let pot = PixelIcon { cv in
        // An hourglass of sand on a leaf.
        cv.hspan(3, 10, 0, 0x8A5A35); cv.hspan(3, 10, 12, 0x8A5A35)
        for y in 1...11 { let w = abs(6 - y) / 2 + 1; cv.hspan(6 - w, 7 + w, y, y < 6 ? 0xDFF4FF : 0xF2E2B0) }
        cv.hspan(6, 7, 6, 0xE0C080); cv.hspan(5, 8, 2, 0xE0C080); cv.hspan(5, 8, 3, 0xE0C080)
        cv.set(11, 5, 0x6CC04A); cv.set(12, 6, 0x8BD66A); cv.set(12, 5, 0x6CC04A)
    }
    static let tree = PixelIcon { cv in
        cv.vspan(6, 0, 5, 0x8A5A35); cv.vspan(7, 0, 4, 0x6B4428)
        cv.blob(6.8, 8.6, 5.2, 4.2, base: 0x6CA84A, light: 0x9AD06A, shade: 0x4E8A3A)
        cv.set(4, 9, 0xFFB7C5); cv.set(9, 10, 0xFFB7C5); cv.set(7, 11, 0xFFE45C)
    }
    static let can = PixelIcon { cv in
        // A watering can.
        cv.rect(2, 1, 7, 7, 0x7FA8C9); cv.hspan(2, 8, 7, 0xA9C8E0); cv.rect(3, 2, 2, 4, 0xA9C8E0)
        cv.set(9, 4, 0x7FA8C9); cv.set(10, 5, 0x7FA8C9); cv.set(11, 6, 0x7FA8C9); cv.set(12, 7, 0x5E86A6); cv.set(12, 6, 0x5E86A6)
        cv.hspan(3, 7, 10, 0x5E86A6); cv.set(3, 9, 0x5E86A6); cv.set(7, 9, 0x5E86A6); cv.set(2, 8, 0x5E86A6); cv.set(8, 8, 0x5E86A6)
    }
}

/// A 14 × 14 pixel drawing, outlined like the rest of the Gremlets art.
struct PixelIcon {
    let image: CGImage
    init(_ draw: (inout PixelCanvas) -> Void) {
        var cv = PixelCanvas(14, 14)
        draw(&cv)
        cv.outline(0.62)
        image = cv.image
    }
}

/// A white card with soft rounded corners and a faint leafy edge.
private final class CardView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = Leafy.card.cgColor
        layer?.cornerRadius = 16
        layer?.borderWidth = 1
        layer?.borderColor = Leafy.edge.cgColor
        layer?.shadowColor = NSColor(srgbRed: 0.3, green: 0.4, blue: 0.2, alpha: 1).cgColor
        layer?.shadowOpacity = 0.06; layer?.shadowRadius = 6; layer?.shadowOffset = CGSize(width: 0, height: -2)
        translatesAutoresizingMaskIntoConstraints = false
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// A button that shows the pointing hand.
private class HoverButton: NSButton {
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

/// A soft rounded pill: mint with green text, or (primary) leaf green with white text. Dims a little while pressed.
private final class PillButton: HoverButton {
    private let primary: Bool
    init(title: String, primary: Bool) {
        self.primary = primary
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 13
        self.title = title
        style()
        heightAnchor.constraint(equalToConstant: 28).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isEnabled: Bool { didSet { style() } }

    private func style() {
        let fill = !isEnabled ? Leafy.paper : primary ? Leafy.leaf : Leafy.mint
        let ink = !isEnabled ? Leafy.soft : primary ? NSColor.white : Leafy.moss
        layer?.backgroundColor = fill.cgColor
        attributedTitle = NSAttributedString(string: "   " + title.trimmingCharacters(in: .whitespaces) + "   ", attributes: [.font: Leafy.font(13, .medium), .foregroundColor: ink])
    }

    override func mouseDown(with event: NSEvent) {
        alphaValue = 0.75
        super.mouseDown(with: event)
        alphaValue = 1
    }
}

/// An on/off switch in leaf green (the system one follows the Mac's accent colour, usually blue).
private final class LeafSwitch: HoverButton {
    init() {
        super.init(frame: .zero)
        setButtonType(.toggle)
        isBordered = false
        title = ""
        widthAnchor.constraint(equalToConstant: 36).isActive = true
        heightAnchor.constraint(equalToConstant: 20).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let on = state == .on
        let track = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: bounds.height / 2 - 1, yRadius: bounds.height / 2 - 1)
        (on ? Leafy.leaf : Leafy.edge).setFill(); track.fill()
        let d = bounds.height - 6
        let knob = NSRect(x: on ? bounds.width - d - 3 : 3, y: 3, width: d, height: d)
        NSColor.white.setFill(); NSBezierPath(ovalIn: knob).fill()
    }
}

/// A number with a word under it, on mint: the garden's tiles.
private final class TileButton: HoverButton {
    init(value: String, label: String) {
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.backgroundColor = Leafy.mint.cgColor
        let para = NSMutableParagraphStyle(); para.alignment = .center
        let s = NSMutableAttributedString(string: value + "\n", attributes: [.font: Leafy.font(20, .semibold), .foregroundColor: Leafy.moss, .paragraphStyle: para])
        s.append(NSAttributedString(string: label, attributes: [.font: Leafy.font(11), .foregroundColor: Leafy.soft, .paragraphStyle: para]))
        attributedTitle = s
        widthAnchor.constraint(equalToConstant: 108).isActive = true
        heightAnchor.constraint(equalToConstant: 62).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) {
        alphaValue = 0.75
        super.mouseDown(with: event)
        alphaValue = 1
    }
}

/// Runs a menu item's own action (with the item as the sender, so its representedObject comes along), then refreshes.
private final class ItemAction: NSObject {
    let item: NSMenuItem
    let after: () -> Void
    init(_ item: NSMenuItem, after: @escaping () -> Void) { self.item = item; self.after = after }

    @objc func fire() {
        if let sel = item.action { NSApp.sendAction(sel, to: item.target, from: item) }
        after()
    }

    @objc func pop(_ sender: NSButton) {
        guard let sub = item.submenu else { return }
        item.submenu = nil   // a menu can only hang off one item: free it to pop up on its own
        sub.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
        after()
    }
}

private final class HomeFlippedView: NSView { override var isFlipped: Bool { true } }
