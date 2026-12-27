import AppKit
import ApplicationServices
import ScreenCaptureKit
import Vision
import GremletsCore

/// Reads what's on screen for the quick bar and Sidekick, only when asked (a double-tap, a Sidekick step):
/// - Accessibility: the front app, its window title, the selected text, the text field you're typing in, and the
///   window's buttons and fields (Sidekick clicks them by id).
/// - Screen Recording: a picture of the front window (its text read on-device by Vision) or of the screen (Sidekick).
/// Nothing is stored. Text leaves the Mac only inside the request you send to Claude.
enum ScreenReader {
    static var canRead: Bool { AXIsProcessTrusted() }
    static var canSee: Bool { CGPreflightScreenCaptureAccess() }

    // MARK: Accessibility helpers

    static func attr<T>(_ el: AXUIElement, _ name: String) -> T? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success else { return nil }
        return v as? T
    }

    static func frame(_ el: AXUIElement) -> CGRect? {
        var pv: CFTypeRef?, sv: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &pv) == .success,
              AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &sv) == .success,
              let pv, let sv, CFGetTypeID(pv) == AXValueGetTypeID(), CFGetTypeID(sv) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        AXValueGetValue(pv as! AXValue, .cgPoint, &p)
        AXValueGetValue(sv as! AXValue, .cgSize, &s)
        return CGRect(origin: p, size: s)
    }

    /// The front app (not Gremlets) and its focused window.
    static func front() -> (app: NSRunningApplication, element: AXUIElement, window: AXUIElement?)? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        let el = AXUIElementCreateApplication(app.processIdentifier)
        let win: AXUIElement? = attr(el, kAXFocusedWindowAttribute)
        return (app, el, win)
    }

    /// The focused text field is a password field.
    static func focusIsSecure() -> Bool {
        guard canRead, let f = front(), let el: AXUIElement = attr(f.element, kAXFocusedUIElementAttribute) else { return false }
        let sub: String? = attr(el, kAXSubroleAttribute)
        return sub == (kAXSecureTextFieldSubrole as String)
    }

    // MARK: The quick bar's context

    /// What's in front right now. The window's text is read only with Screen Recording on (and `withScreen`).
    static func context(withScreen: Bool, done: @escaping (ScreenContext?, pid_t?) -> Void) {
        guard let f = front() else { done(nil, nil); return }
        var ctx = ScreenContext(app: f.app.localizedName ?? "an app")
        var windowID: CGWindowID?
        if canRead {
            if let w = f.window {
                ctx.window = attr(w, kAXTitleAttribute)
                // AXDocument: a file URL for documents, Terminal's and VS Code's folder or file; a web address in Safari.
                if let doc: String = attr(w, kAXDocumentAttribute) {
                    if let u = URL(string: doc), u.isFileURL { ctx.path = u.path } else if doc.hasPrefix("http") { ctx.url = doc }
                }
                if ctx.url == nil, let u = browserURL(f.app) { ctx.url = u }
            }
            if let el: AXUIElement = attr(f.element, kAXFocusedUIElementAttribute) {
                let sub: String? = attr(el, kAXSubroleAttribute)
                if sub != (kAXSecureTextFieldSubrole as String) {
                    if let sel: String = attr(el, kAXSelectedTextAttribute), !sel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        ctx.selection = sel
                    }
                    let role: String? = attr(el, kAXRoleAttribute)
                    if role == (kAXTextAreaRole as String) || role == (kAXTextFieldRole as String),
                       let v: String = attr(el, kAXValueAttribute), !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        ctx.field = v
                    }
                }
            }
        }
        // The front window's id, for the picture.
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        windowID = list.first { ($0[kCGWindowOwnerPID as String] as? pid_t) == f.app.processIdentifier && ($0[kCGWindowLayer as String] as? Int) == 0 }
            .flatMap { $0[kCGWindowNumber as String] as? CGWindowID }
        let pid = f.app.processIdentifier
        guard withScreen, canSee, let windowID, #available(macOS 14, *) else { done(ctx, pid); return }
        Task {
            let shot = await windowText(windowID)
            DispatchQueue.main.async {
                if let text = shot?.text, !text.isEmpty { ctx.screen = text }
                ctx.image = shot?.image
                done(ctx, pid)
            }
        }
    }

    /// The front tab's address in Chrome-family browsers and Safari, through Accessibility (the toolbar's address field).
    static func browserURL(_ app: NSRunningApplication) -> String? {
        let browsers = ["com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac", "company.thebrowser.Browser", "com.apple.Safari", "org.mozilla.firefox"]
        guard let id = app.bundleIdentifier, browsers.contains(id) else { return nil }
        let el = AXUIElementCreateApplication(app.processIdentifier)
        guard let win: AXUIElement = attr(el, kAXFocusedWindowAttribute) else { return nil }
        // A web area carries AXURL.
        var stack: [(AXUIElement, Int)] = [(win, 0)], seen = 0
        while let (e, depth) = stack.popLast(), seen < 400 {
            seen += 1
            if let role: String = attr(e, kAXRoleAttribute), role == "AXWebArea" {
                var v: CFTypeRef?
                if AXUIElementCopyAttributeValue(e, "AXURL" as CFString, &v) == .success, let u = v as? URL { return u.absoluteString }
            }
            if depth < 8, let kids: [AXUIElement] = attr(e, kAXChildrenAttribute) { stack += kids.map { ($0, depth + 1) } }
        }
        return nil
    }

    /// The window's text, top to bottom, recognized on-device.
    @available(macOS 14, *)
    static func windowText(_ id: CGWindowID) async -> (text: String, image: String?)? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true),
              let win = content.windows.first(where: { $0.windowID == id }) else { return nil }
        let cfg = SCStreamConfiguration()
        cfg.width = Int(win.frame.width * 2); cfg.height = Int(win.frame.height * 2)
        cfg.showsCursor = false
        guard let img = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: win), configuration: cfg) else { return nil }
        return (recognize(img), save(img))
    }

    /// The window's picture as a JPEG in a temporary folder (a hand-off copies it to its task; the rest are cleared).
    static func save(_ img: CGImage) -> String? {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("gremlets-shots", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Keep only the last few.
        if let old = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]), old.count > 6 {
            for u in old.sorted(by: { ($0.path) < ($1.path) }).dropLast(5) { try? FileManager.default.removeItem(at: u) }
        }
        let url = dir.appendingPathComponent("\(Int(Date().timeIntervalSince1970 * 1000)).jpg")
        let rep = NSBitmapImageRep(cgImage: img)
        guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else { return nil }
        return (try? data.write(to: url)) != nil ? url.path : nil
    }

    static func recognize(_ img: CGImage) -> String {
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = true
        try? VNImageRequestHandler(cgImage: img).perform([req])
        let lines = (req.results ?? []).compactMap { o -> (CGRect, String)? in
            guard let t = o.topCandidates(1).first?.string else { return nil }
            return (o.boundingBox, t)
        }
        // Top to bottom, then left to right on the same line.
        let sorted = lines.sorted { a, b in
            abs(a.0.midY - b.0.midY) < 0.008 ? a.0.minX < b.0.minX : a.0.midY > b.0.midY
        }
        return sorted.map(\.1).joined(separator: "\n")
    }

    // MARK: Sidekick's eyes

    struct Control { var id: Int; var role: String; var label: String; var frame: CGRect }

    /// The front window's clickable controls and fields (at most `limit`), in global screen points.
    static func controls(limit: Int = 120) -> (app: String, window: String?, items: [Control]) {
        guard canRead, let f = front() else { return (NSWorkspace.shared.frontmostApplication?.localizedName ?? "", nil, []) }
        var items: [Control] = []
        let interesting: Set<String> = [kAXButtonRole, kAXTextFieldRole, kAXTextAreaRole, kAXCheckBoxRole, kAXRadioButtonRole,
                                        kAXPopUpButtonRole, kAXMenuButtonRole, "AXLink", kAXTabGroupRole, kAXComboBoxRole,
                                        kAXCellRole, kAXRowRole, kAXSliderRole, "AXSearchField", kAXMenuItemRole, kAXStaticTextRole] as Set<String>
        var visited = 0
        func walk(_ el: AXUIElement, depth: Int) {
            guard items.count < limit, depth < 14, visited < 2500 else { return }
            visited += 1
            let role: String = attr(el, kAXRoleAttribute) ?? ""
            if interesting.contains(role), let fr = frame(el), fr.width > 2, fr.height > 2 {
                let title: String = attr(el, kAXTitleAttribute) ?? ""
                let desc: String = attr(el, kAXDescriptionAttribute) ?? ""
                let help: String = attr(el, kAXHelpAttribute) ?? ""
                let value: String = (role == kAXStaticTextRole || role == kAXTextFieldRole || role == kAXTextAreaRole || role == kAXCellRole)
                    ? (attr(el, kAXValueAttribute) ?? "") : ""
                let placeholder: String = attr(el, kAXPlaceholderValueAttribute) ?? ""
                let label = [title, desc, placeholder, value, help].first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
                // Bare static text only when it says something (headings, cell contents).
                if role != kAXStaticTextRole || !label.isEmpty {
                    items.append(Control(id: items.count + 1, role: role.replacingOccurrences(of: "AX", with: ""),
                                         label: DeskText.clip(label.replacingOccurrences(of: "\n", with: " "), 60), frame: fr))
                }
            }
            let kids: [AXUIElement] = attr(el, kAXChildrenAttribute) ?? []
            for k in kids { walk(k, depth: depth + 1) }
        }
        if let w = f.window { walk(w, depth: 0) }
        let title: String? = f.window.flatMap { attr($0, kAXTitleAttribute) }
        return (f.app.localizedName ?? "", title, items)
    }

    /// The main display as a picture at most 1280 wide, with how its points map back.
    @available(macOS 14, *)
    static func screenshot() async -> (CGImage, SidekickFrame)? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else { return nil }
        let bounds = CGDisplayBounds(display.displayID)
        let size = SidekickFrame.shotSize(width: bounds.width, height: bounds.height)
        let cfg = SCStreamConfiguration()
        cfg.width = size.w; cfg.height = size.h
        cfg.showsCursor = true
        // Gremlets' own windows (the Sidekick Gremlet, the stop pill) stay out of the picture.
        let mine = content.windows.filter { $0.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier }
        guard let img = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: display, excludingWindows: mine), configuration: cfg) else { return nil }
        return (img, SidekickFrame(originX: bounds.minX, originY: bounds.minY, width: bounds.width, height: bounds.height,
                                   shotWidth: img.width, shotHeight: img.height))
    }

    static func png(_ img: CGImage) -> Data? {
        let rep = NSBitmapImageRep(cgImage: img)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.7])
    }
}
