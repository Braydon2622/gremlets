import AppKit

/// What a Gremlet says: a little paper card in the same pixels they're made of, with the Gremlet's name on a leaf-green
/// (or berry, or honey...) tab when you've spoken to it, dark hand-drawn letters, and a tail pointing at whoever's
/// talking. An optional small second line carries the facts ("12 edits · 8 min").
enum SpeechBubble {
    struct Words: Equatable {
        var text: String
        /// On the tab: who's talking (or which project).
        var name: String?
        /// Small print under the words.
        var note: String?
        init(_ text: String, name: String? = nil, note: String? = nil) { self.text = text; self.name = name; self.note = note }
    }

    /// Tab colours: leaf, berry, pond, honey, plum, clay (dark enough for cream letters).
    static let tints: [UInt32] = [0x4C8A3B, 0xB8436B, 0x2F7C96, 0xA86A12, 0x7352A8, 0xB4532F]
    static func tint(for id: Int) -> UInt32 { tints[abs(id) % tints.count] }
    /// The words without the emoji (there's no lettering for them, and the Gremlet's own face says it better).
    static func plain(_ s: String) -> String {
        let kept = s.filter { c in !c.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0.value == 0xFE0F } && !"✨☀︎⛈✓".contains(c) }
        let t = kept.split(separator: " ").joined(separator: " ")
        return t.isEmpty ? s : t
    }

    static let ink: UInt32 = 0x3A2A20, soft: UInt32 = 0x7F6A58, paper: UInt32 = 0xFFF9EA, shade: UInt32 = 0xEBDDC0

    /// One word on the card, so they can turn up one after another as it talks.
    struct Card { let image: CGImage; let size: CGSize; let words: [CGRect]; let tail: CGFloat }

    /// Screen points for one letter pixel: three device pixels on a Retina screen, so it's always crisp.
    static func pixel(_ scale: CGFloat) -> CGFloat { scale >= 2 ? 1.5 : 2 }

    private static func color(_ h: UInt32) -> CGColor { CGColor(srgbRed: CGFloat(h >> 16 & 0xFF) / 255, green: CGFloat(h >> 8 & 0xFF) / 255, blue: CGFloat(h & 0xFF) / 255, alpha: 1) }
    private static func fallback(_ px: CGFloat) -> NSFont {
        let base = NSFont.systemFont(ofSize: 8.4 * px, weight: .semibold)
        return base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 8.4 * px) } ?? base
    }

    /// How wide a letter is, in letter pixels.
    private static func width(_ c: Character, _ px: CGFloat) -> Int {
        if c == " " || c == "\u{A0}" { return PixelFont.space }
        if let g = PixelFont.glyphs[c] { return g[0].count }
        return Int((NSAttributedString(string: String(c), attributes: [.font: fallback(px)]).size().width / px).rounded(.up))
    }
    private static func width(_ s: String, _ px: CGFloat) -> Int { max(0, s.reduce(0) { $0 + width($1, px) + 1 } - 1) }

    /// Breaks into lines, evenly: two lines of about the same length rather than a long one and a leftover word.
    private static func lines(_ text: String, px: CGFloat, max most: Int, limit: Int) -> [String] {
        let words = text.split(separator: " ").flatMap { w -> [String] in
            // (A path or a link with no spaces in it: cut to fit.)
            var out: [String] = [], cur = ""
            for ch in w { if width(cur + String(ch), px) > most { out.append(cur); cur = "" }; cur.append(ch) }
            return out + [cur]
        }
        func wrap(_ w: Int) -> [String] {
            var out: [String] = [], cur = ""
            for word in words { let t = cur.isEmpty ? word : cur + " " + word; if width(t, px) <= w || cur.isEmpty { cur = t } else { out.append(cur); cur = word } }
            return cur.isEmpty ? out : out + [cur]
        }
        var best = wrap(most)
        let count = best.count
        var w = most
        while w > 40, count > 1 { w -= 4; let t = wrap(w); if t.count > count || t.contains(where: { width($0, px) > w }) { break }; best = t }
        if best.count > limit { best = Array(best.prefix(limit)); best[limit - 1] += "…" }
        return best
    }

    static func card(_ w: Words, tint: UInt32, scale: CGFloat, tail hasTail: Bool = true) -> Card? {
        let px = pixel(scale)
        let body = lines(w.text, px: px, max: 128, limit: 5)
        guard !body.isEmpty else { return nil }
        // (Facts break between one and the next, never with a dot left hanging.)
        let note = (w.note.map { lines($0.replacingOccurrences(of: " · ", with: " ·\u{A0}"), px: px, max: 128, limit: 2) } ?? []).map {
            var l = $0; while let c = l.first, c == "·" || c.isWhitespace { l.removeFirst() }; while let c = l.last, c == "·" || c.isWhitespace { l.removeLast() }; return l
        }
        let name = w.name.map { n -> String in var s = n; while width(s, px) > 100, s.count > 1 { s.removeLast() }; return s.count < n.count ? s + "…" : s }
        let lineH = 11, padX = 7, padY = 6, tail = hasTail ? 6 : 0, tab = name == nil ? 0 : 12
        let nameW = name.map { width($0, px) + 9 } ?? 0
        let inner = max((body + note).map { width($0, px) }.max() ?? 0, nameW - 2, 14)
        let cw = inner + padX * 2, rows = body.count * lineH - 4 + (note.isEmpty ? 0 : 5 + note.count * lineH - 4)
        let ch = rows + padY * 2 + 1, tw = cw + 2, th = ch + tab + tail + 2          // (a pixel of shadow below)
        let W = Int((CGFloat(tw) * px * scale).rounded(.up)), H = Int((CGFloat(th) * px * scale).rounded(.up))
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale * px, y: scale * px)
        // (Letter pixels, from the top left.)
        func fill(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: CGColor) { ctx.setFillColor(c); ctx.fill(CGRect(x: x, y: th - y - h, width: w, height: h)) }
        /// A plate with its corners rounded off, two pixels in.
        func plate(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ c: CGColor) { fill(x + 2, y, w - 4, h, c); fill(x + 1, y + 1, w - 2, h - 2, c); fill(x, y + 2, w, h - 4, c) }
        func write(_ s: String, _ x0: Int, _ y: Int, _ c: UInt32) {
            var x = x0
            for chr in s {
                if let g = PixelFont.glyphs[chr] {
                    ctx.setFillColor(color(c))
                    for (r, row) in g.enumerated() { for (k, on) in row.enumerated() where on { ctx.fill(CGRect(x: x + k, y: th - (y + r) - 1, width: 1, height: 1)) } }
                } else if chr != " ", chr != "\u{A0}" {
                    ctx.saveGState(); ctx.scaleBy(x: 1 / px, y: 1 / px)
                    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
                    let f = fallback(px)
                    let ns = NSColor(cgColor: color(c)) ?? .black
                    NSAttributedString(string: String(chr), attributes: [.font: f, .foregroundColor: ns]).draw(at: CGPoint(x: CGFloat(x) * px, y: CGFloat(th - y - 7) * px + f.descender))
                    NSGraphicsContext.restoreGraphicsState(); ctx.restoreGState()
                }
                x += width(chr, px) + 1
            }
        }
        let top = tab, mid = cw / 2, dark = color(ink)
        // Shadow, edge, tail, paper.
        ctx.setAlpha(0.2); plate(1, top + 2, cw, ch, dark); ctx.setAlpha(1)
        plate(0, top, cw, ch, dark)
        for k in 0..<tail { fill(mid - 4 + k / 2, top + ch - 1 + k, max(2, 9 - k * 2 + k / 2), 1, dark) }
        plate(1, top + 1, cw - 2, ch - 2, color(shade)); plate(1, top + 1, cw - 2, ch - 3, color(paper))
        for k in 0..<max(0, tail - 1) { fill(mid - 3 + k / 2, top + ch - 2 + k, max(1, 7 - k * 2 + k / 2), 1, color(k == 0 ? shade : paper)) }
        var rects: [CGRect] = []
        func rect(_ x: Int, _ y: Int, _ w: Int) -> CGRect { CGRect(x: CGFloat(x) * px, y: CGFloat(th - y - 9) * px, width: CGFloat(w) * px, height: 9 * px) }
        if let name {
            // The tab, tucked behind the card's top left edge, with a leaf growing out of the end of it.
            let t = color(tint)
            plate(4, 0, nameW, 16, dark); plate(5, 1, nameW - 2, 14, t)
            fill(3, top + 2, nameW + 3, 4, color(paper)); fill(4, top, nameW + 1, 1, dark); fill(4, top + 1, nameW + 1, 1, color(paper))
            write(name, 9, 2, 0xFFF9EA)
            let lx = 4 + nameW
            for (dx, dy, dw) in [(1, 3, 3), (0, 4, 5), (0, 5, 4), (0, 6, 2)] { fill(lx + dx, dy, dw, 1, color(0x5E9E46)) }
            fill(lx + 2, 4, 2, 1, color(0x8BD66A))
        }
        var y = top + padY
        for l in body {
            var x = (cw - width(l, px)) / 2
            for word in l.split(separator: " ").map(String.init) { rects.append(rect(x, y, width(word, px) + 1)); x += width(word, px) + 1 + PixelFont.space + 1 }
            write(l, (cw - width(l, px)) / 2, y, ink); y += lineH
        }
        if !note.isEmpty {
            // A dotted rule, then the small print.
            for x in stride(from: padX, to: cw - padX, by: 3) { fill(x, y - 2, 1, 1, color(0xCDBA98)) }
            y += 2
            for l in note { let x = (cw - width(l, px)) / 2; rects.append(rect(x, y, width(l, px) + 1)); write(l, x, y, soft); y += lineH }
        }
        return ctx.makeImage().map { Card(image: $0, size: CGSize(width: CGFloat(W) / scale, height: CGFloat(H) / scale), words: rects, tail: CGFloat(mid) * px) }
    }
}
