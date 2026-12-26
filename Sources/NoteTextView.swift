import AppKit

/// Handles typing. It is invisible: `render()` draws the writing into a bitmap, and the renderer
/// puts that bitmap on the paper, so text and caret bend and crease with it.
final class NoteTextView: NSTextView {
    static let inset = NSPoint(x: 20, y: 20)
    static let area = NSSize(width: Note.side - 34, height: Note.side - 38)
    static let indent: CGFloat = 19
    static let inkColor = NSColor(srgbRed: 0.25, green: 0.18, blue: 0.08, alpha: 0.88)

    var changed: () -> Void = {}
    var finished: () -> Void = {}
    var toss: () -> Void = {}
    var full: () -> Void = {}
    /// Progress of a pen stroke per paragraph index, while it is being drawn.
    var strokes: [Int: CGFloat] = [:]
    static let tickPart: CGFloat = 0.3      // of the pen's time goes to the tick, the rest to crossing out
    /// Whether there is anything to cross out in this line.
    func hasWords(_ line: Int) -> Bool {
        let all = string.split(separator: "\n", omittingEmptySubsequences: false)
        return all.indices.contains(line) && all[line].contains { !$0.isWhitespace && $0 != Mark.open && $0 != Mark.done }
    }
    var ticked: (Int) -> Void = { _ in }
    var caretOn = false
    private(set) var fontSize: CGFloat = 17
    private var styling = false

    static func make() -> NoteTextView {
        let storage = NSTextStorage(), lm = NSLayoutManager(), tc = NSTextContainer(size: NSSize(width: area.width, height: 10_000))
        tc.lineFragmentPadding = 0; storage.addLayoutManager(lm); lm.addTextContainer(tc)
        let v = NoteTextView(frame: NSRect(origin: .zero, size: area), textContainer: tc)
        keep.append(storage)
        v.isRichText = false; v.allowsUndo = true; v.drawsBackground = false; v.alphaValue = 0
        v.isVerticallyResizable = false; v.isHorizontallyResizable = false
        v.insertionPointColor = .clear; v.focusRingType = .none
        v.isAutomaticQuoteSubstitutionEnabled = false; v.isAutomaticDashSubstitutionEnabled = false
        v.isAutomaticSpellingCorrectionEnabled = false; v.isContinuousSpellCheckingEnabled = false
        v.isAutomaticTextCompletionEnabled = false; v.isGrammarCheckingEnabled = false
        v.inlinePredictionType = .no; v.writingToolsBehavior = .none
        return v
    }
    private static var keep: [NSTextStorage] = []
    deinit { let s = textStorage; Self.keep.removeAll { $0 === s } }

    // MARK: text and style

    var contents: String {
        get { string }
        set { textStorage?.setAttributedString(NSAttributedString(string: newValue)); style(); undoManager?.removeAllActions() }
    }

    private static func font(_ s: CGFloat) -> NSFont { NSFont(name: "ChalkboardSE-Light", size: s) ?? .systemFont(ofSize: s) }

    private static func apply(_ size: CGFloat, to s: NSTextStorage) {
        let f = font(size), str = s.string as NSString, all = NSRange(location: 0, length: str.length)
        let lh = (size * 1.42).rounded(), ind = indent * (0.5 + 0.5 * size / 17)
        func para(_ head: CGFloat) -> NSParagraphStyle {
            let p = NSMutableParagraphStyle(); p.minimumLineHeight = lh; p.maximumLineHeight = lh; p.headIndent = head
            return p
        }
        s.beginEditing()
        s.setAttributes([.font: f, .foregroundColor: inkColor, .paragraphStyle: para(0)], range: all)
        str.enumerateSubstrings(in: all, options: [.byParagraphs, .substringNotRequired]) { _, r, full, _ in
            guard r.length > 0, Mark.isMark(str.character(at: r.location)) else { return }
            s.addAttribute(.paragraphStyle, value: para(ind), range: full)
            // the mark's own glyph is hidden; the font is fixed so its width is the same everywhere
            let mf = NSFont.systemFont(ofSize: 10), w = ("○" as NSString).size(withAttributes: [.font: mf]).width
            s.addAttributes([.font: mf, .foregroundColor: NSColor.clear, .kern: ind - w], range: NSRange(location: r.location, length: 1))
            if str.character(at: r.location) == 0x25CF, r.length > 1 {
                s.addAttribute(.foregroundColor, value: inkColor.withAlphaComponent(0.5), range: NSRange(location: r.location + 1, length: r.length - 1))
            }
        }
        s.endEditing()
    }

    /// Largest writing size at which the text still fits on the note, like writing smaller by hand.
    private static func fit(_ text: String) -> CGFloat? {
        let s = NSTextStorage(string: text), lm = NSLayoutManager(), tc = NSTextContainer(size: NSSize(width: area.width, height: 10_000))
        tc.lineFragmentPadding = 0; s.addLayoutManager(lm); lm.addTextContainer(tc)
        for size in stride(from: CGFloat(17), through: 9, by: -1) {
            apply(size, to: s); lm.ensureLayout(for: tc)
            if max(lm.usedRect(for: tc).maxY, lm.extraLineFragmentRect.maxY) <= area.height { return size }
        }
        return nil
    }

    func style() {
        guard let s = textStorage, !styling else { return }
        styling = true; defer { styling = false }
        fontSize = Self.fit(string) ?? 9
        Self.apply(fontSize, to: s)
        typingAttributes = [.font: Self.font(fontSize), .foregroundColor: Self.inkColor]
    }

    /// Marks only make sense at the start of a line; joining lines must not leave one behind.
    private func tidyMarks() {
        guard let s = textStorage, !hasMarkedText() else { return }
        let str = s.string as NSString
        for i in stride(from: str.length - 1, to: 0, by: -1) where Mark.isMark(str.character(at: i)) && str.character(at: i - 1) != 10 {
            let sel = selectedRange()
            s.replaceCharacters(in: NSRange(location: i, length: 1), with: "")
            if sel.location > i { setSelectedRange(NSRange(location: sel.location - 1, length: sel.length)) }
        }
    }

    override func shouldChangeText(in r: NSRange, replacementString t: String?) -> Bool {
        if let t, !t.isEmpty {
            let next = (string as NSString).replacingCharacters(in: r, with: t)
            if Self.fit(next) == nil { full(); return false }     // no room left on the paper
        }
        return super.shouldChangeText(in: r, replacementString: t)
    }

    override func didChangeText() {
        super.didChangeText()
        tidyMarks()
        if !hasMarkedText() { style() }
        changed()
    }

    // MARK: checklist

    private var ns: NSString { string as NSString }
    private func paragraph(_ at: Int) -> NSRange { ns.paragraphRange(for: NSRange(location: min(at, ns.length), length: 0)) }
    private func hasMark(_ p: NSRange) -> Bool { p.length > 0 && p.location < ns.length && Mark.isMark(ns.character(at: p.location)) }

    private func replace(_ r: NSRange, _ s: String) {
        guard shouldChangeText(in: r, replacementString: s) else { return }
        textStorage?.replaceCharacters(in: r, with: s); didChangeText()
    }

    func toggle(at location: Int) {
        let p = paragraph(location); guard hasMark(p) else { return }
        let done = ns.character(at: p.location) == 0x25CF, sel = selectedRange()
        let index = ns.substring(to: p.location).filter { $0 == "\n" }.count
        strokes[index] = done ? nil : 0
        replace(NSRange(location: p.location, length: 1), String(done ? Mark.open : Mark.done))
        setSelectedRange(sel)
        if !done { ticked(index) }
    }

    /// Character index of the checklist mark under a point in this view, if any.
    func mark(at pt: NSPoint) -> Int? {
        circles().first { $0.rect.insetBy(dx: -6, dy: -5).contains(pt) }?.location
    }

    override func insertNewline(_ sender: Any?) {
        let sel = selectedRange(), p = paragraph(sel.location)
        guard hasMark(p) else { return super.insertNewline(sender) }
        let body = ns.substring(with: p).dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
        if body.isEmpty { replace(NSRange(location: p.location, length: 1), "") }   // Return on an empty item ends the list
        else { insertText("\n" + String(Mark.open), replacementRange: sel) }
    }

    private func eraseMark() -> Bool {
        let sel = selectedRange(), p = paragraph(sel.location)
        guard sel.length == 0, hasMark(p), sel.location == p.location + 1 else { return false }
        replace(NSRange(location: p.location, length: 1), "")
        return true
    }
    override func deleteBackward(_ s: Any?) { if !eraseMark() { super.deleteBackward(s) } }
    override func deleteWordBackward(_ s: Any?) { if !eraseMark() { super.deleteWordBackward(s) } }

    override func insertText(_ s: Any, replacementRange r: NSRange) {
        super.insertText(s, replacementRange: r)
        // "- " or "[] " at the start of a line begins an item
        let sel = selectedRange(), p = paragraph(sel.location)
        guard (s as? String) == " ", !hasMark(p) else { return }
        let head = ns.substring(with: NSRange(location: p.location, length: sel.location - p.location))
        if ["- ", "* ", "[] ", "[ ] "].contains(head) { replace(NSRange(location: p.location, length: head.count), String(Mark.open)) }
    }

    override func paste(_ sender: Any?) {
        guard let t = NSPasteboard.general.string(forType: .string) else { return }
        let lines = t.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n").map { l -> String in
            for (a, b) in [("- [ ] ", Mark.open), ("- [x] ", Mark.done), ("☐ ", Mark.open), ("☑ ", Mark.done), ("- ", Mark.open), ("• ", Mark.open)] where l.hasPrefix(a) {
                return String(b) + l.dropFirst(a.count)
            }
            return l
        }
        insertText(lines.joined(separator: "\n"), replacementRange: selectedRange())
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        var out = ranges
        if ranges.count == 1, let r = ranges.first?.rangeValue, r.length == 0, r.location < ns.length, Mark.isMark(ns.character(at: r.location)),
           r.location == 0 || ns.character(at: r.location - 1) == 10 {
            // the caret never stands in front of a mark; moving left from the item goes to the line above
            let back = selectedRange().location == r.location + 1 && r.location > 0
            out = [NSValue(range: NSRange(location: back ? r.location - 1 : r.location + 1, length: 0))]
        }
        super.setSelectedRanges(out, affinity: affinity, stillSelecting: stillSelecting)
        caretOn = true
        if !styling { changed() }
    }

    override func cancelOperation(_ sender: Any?) { finished() }

    // There is no visible menu bar, so the usual shortcuts are handled here.
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard window?.isKeyWindow == true else { return false }
        let m = e.modifierFlags.intersection([.command, .shift, .option, .control])
        if m == .command {
            if e.keyCode == 51 { toss(); return true }
            if e.keyCode == 36 { toggle(at: selectedRange().location); return true }
            switch e.charactersIgnoringModifiers {
            case "c": copy(nil); return true
            case "x": cut(nil); return true
            case "v": paste(nil); return true
            case "a": selectAll(nil); return true
            case "z": undoManager?.undo(); return true
            default: break
            }
        } else if m == [.command, .shift], e.charactersIgnoringModifiers?.lowercased() == "z" { undoManager?.redo(); return true }
        return super.performKeyEquivalent(with: e)
    }

    override func mouseDown(with e: NSEvent) {
        if let i = mark(at: convert(e.locationInWindow, from: nil)) { toggle(at: i); return }
        super.mouseDown(with: e)
    }
    override func menu(for event: NSEvent) -> NSMenu? { superview?.menu(for: event) }
    override func draw(_ dirtyRect: NSRect) {}
    override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {}

    // MARK: handwriting

    private struct Circle { var rect: NSRect; var done: Bool; var location: Int; var paragraph: Int }

    private func circles() -> [Circle] {
        guard let lm = layoutManager, let tc = textContainer else { return [] }
        lm.ensureLayout(for: tc)
        var out: [Circle] = [], loc = 0, n = 0
        for line in string.components(separatedBy: "\n") {
            if let c = line.utf16.first, Mark.isMark(c) {
                let frag = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: loc), effectiveRange: nil)
                let d = fontSize * 0.56
                out.append(Circle(rect: NSRect(x: 1, y: frag.minY + frag.height * 0.56 - d / 2, width: d, height: d), done: c == 0x25CF, location: loc, paragraph: n))
            }
            loc += line.utf16.count + 1; n += 1
        }
        return out
    }

    private static func wobble(_ i: Int, _ k: Int) -> CGFloat {
        let v = sin(Double(i * 131 + k * 71) * 12.9898) * 43758.5453
        return CGFloat(v - v.rounded(.down)) - 0.5
    }

    /// A line as drawn by a hand, up to `progress` of its length.
    private static func penLine(from a: NSPoint, to b: NSPoint, seed: Int, progress: CGFloat) -> NSBezierPath {
        let p = NSBezierPath(), steps = max(3, Int(hypot(b.x - a.x, b.y - a.y) / 14)); p.lineCapStyle = .round; p.lineJoinStyle = .round
        var pts = (0...steps).map { i -> NSPoint in
            let t = CGFloat(i) / CGFloat(steps)
            return NSPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t + wobble(seed, i) * 1.7)
        }
        let end = CGFloat(steps) * progress, whole = min(steps, Int(end))
        if whole < steps {
            let f = end - CGFloat(whole), q = pts[whole], r = pts[whole + 1]
            pts = Array(pts[0...whole]) + [NSPoint(x: q.x + (r.x - q.x) * f, y: q.y + (r.y - q.y) * f)]
        }
        p.move(to: pts[0])
        for i in 1..<pts.count {
            let q = pts[max(0, i - 2)], a = pts[i - 1], b = pts[i], r = pts[min(pts.count - 1, i + 1)]
            p.curve(to: b, controlPoint1: NSPoint(x: a.x + (b.x - q.x) / 6, y: a.y + (b.y - q.y) / 6), controlPoint2: NSPoint(x: b.x - (r.x - a.x) / 6, y: b.y - (r.y - a.y) / 6))
        }
        return p
    }

    /// A tick in one quick movement: a short press down, a soft turn, and a flick that thins out.
    /// No two are alike in size, lean or reach.
    private static func penTick(_ r: NSRect, seed: Int, progress: CGFloat) -> NSBezierPath {
        func v(_ k: Int, _ amount: CGFloat) -> CGFloat { wobble(seed, k) * 2 * amount * r.width }
        func at(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        // starts and turns only just outside the circle
        let a = NSPoint(x: at(-0.10, 0).x + v(1, 0.05), y: at(0, 0.34).y + v(2, 0.07))
        let b = NSPoint(x: at(0.47, 0).x + v(3, 0.05), y: at(0, 1.12).y + v(4, 0.05))
        let e = NSPoint(x: at(1.50, 0).x + v(5, 0.16), y: at(0, -0.34).y + v(6, 0.14))
        let down = NSPoint(x: a.x + (b.x - a.x) * 0.66, y: a.y + (b.y - a.y) * 0.34)
        let bow = 0.07 + wobble(seed, 8) * 0.08
        let up = NSPoint(x: b.x + (e.x - b.x) * (0.45 - bow), y: b.y + (e.y - b.y) * (0.45 + bow))
        func curve(_ p: NSPoint, _ c: NSPoint, _ q: NSPoint, _ t: CGFloat) -> NSPoint {
            let u = 1 - t; return NSPoint(x: u * u * p.x + 2 * u * t * c.x + t * t * q.x, y: u * u * p.y + 2 * u * t * c.y + t * t * q.y)
        }
        let path = NSBezierPath(), n = 90, turn: CGFloat = 0.33, press = 1 + wobble(seed, 9) * 0.16
        guard progress > 0 else { return path }
        func raw(_ t: CGFloat) -> NSPoint { t < turn ? curve(a, down, b, t / turn) : curve(b, up, e, (t - turn) / (1 - turn)) }
        for i in 0...n {
            let t = CGFloat(i) / CGFloat(n); if t > progress { break }
            // averaging along the stroke rounds the turn the way a moving hand does
            let h = min(0.055, t, 1 - t); var p = NSPoint.zero
            for k in -3...3 { let q = raw(t + h * CGFloat(k) / 3); p.x += q.x / 7; p.y += q.y / 7 }
            let w = t < turn ? 0.74 + 0.26 * (t / turn) : 1 - 0.52 * pow((t - turn) / (1 - turn), 1.5)
            let d = 1.62 * press * w * (1 + wobble(seed, 20 + i / 9) * 0.05)
            path.appendOval(in: NSRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d))
        }
        path.windingRule = .nonZero
        return path
    }

    private static func penCircle(_ r: NSRect, seed: Int) -> NSBezierPath {
        let p = NSBezierPath(), c = NSPoint(x: r.midX, y: r.midY), n = 10
        let pts = (0...n).map { i -> NSPoint in
            let a = CGFloat(i) / CGFloat(n) * (6.5 + wobble(seed, 40) * 0.7) - 1.9 + wobble(seed, 41), rad = r.width / 2 * (1 + wobble(seed, i) * 0.09 + CGFloat(i) * 0.006)
            return NSPoint(x: c.x + cos(a) * rad, y: c.y + sin(a) * rad * (0.95 + wobble(seed, 42) * 0.12))
        }
        p.move(to: pts[0])
        for i in 1..<pts.count {
            let q = pts[max(0, i - 2)], a = pts[i - 1], b = pts[i], s = pts[min(pts.count - 1, i + 1)]
            p.curve(to: b, controlPoint1: NSPoint(x: a.x + (b.x - q.x) / 6, y: a.y + (b.y - q.y) / 6), controlPoint2: NSPoint(x: b.x - (s.x - a.x) / 6, y: b.y - (s.y - a.y) / 6))
        }
        p.lineCapStyle = .round
        return p
    }

    private static let scale: CGFloat = 4
    private lazy var canvas: CGContext = {
        let n = Int(Note.side * Self.scale)
        return CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: PaperRenderer.space, bitmapInfo: PaperRenderer.bgra)!
    }()

    /// Draws the writing (plus selection and caret while editing) the size of the whole note.
    func render(editing: Bool) -> CGContext {
        let ctx = canvas, side = Note.side
        ctx.clear(CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
        guard let lm = layoutManager, let tc = textContainer else { return ctx }
        ctx.saveGState(); defer { ctx.restoreGState() }
        ctx.scaleBy(x: Self.scale, y: Self.scale); ctx.translateBy(x: 0, y: side); ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: Self.inset.x, y: Self.inset.y)
        let old = NSGraphicsContext.current; defer { NSGraphicsContext.current = old }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        lm.ensureLayout(for: tc)
        let sel = selectedRange(), ink = Self.inkColor

        if editing, sel.length > 0 {     // highlighter
            NSColor(srgbRed: 1, green: 0.55, blue: 0.15, alpha: 0.35).setFill()
            let g = lm.glyphRange(forCharacterRange: sel, actualCharacterRange: nil)
            lm.enumerateEnclosingRects(forGlyphRange: g, withinSelectedGlyphRange: g, in: tc) { r, _ in
                NSBezierPath(roundedRect: r.insetBy(dx: 0, dy: 1), xRadius: 3, yRadius: 3).fill()
            }
        }
        lm.drawGlyphs(forGlyphRange: lm.glyphRange(for: tc), at: .zero)

        let empty = string.allSatisfy { Mark.isMark($0.utf16.first!) || $0.isWhitespace }
        if empty, !string.contains("\n") {
            let marked = string.utf16.first.map(Mark.isMark) ?? false
            let lh = (fontSize * 1.42).rounded(), p = NSMutableParagraphStyle(); p.minimumLineHeight = lh; p.maximumLineHeight = lh
            ("task number 1" as NSString).draw(at: NSPoint(x: marked ? Self.indent : 0, y: 0),
                withAttributes: [.font: Self.font(fontSize), .foregroundColor: ink.withAlphaComponent(0.42), .paragraphStyle: p])
        }

        for c in circles() {
            let alpha: CGFloat = empty ? 0.42 : c.done ? 0.5 : 0.88
            ink.withAlphaComponent(alpha).setStroke()
            let o = Self.penCircle(c.rect, seed: c.paragraph + 3); o.lineWidth = 1.35; o.stroke()
            guard c.done else { continue }
            let t = strokes[c.paragraph] ?? 1
            // tick first, then the pen crosses the words out
            ink.withAlphaComponent(0.88).setFill()
            Self.penTick(c.rect, seed: c.paragraph * 5 + 11, progress: min(1, t / Self.tickPart)).fill()

            let para = paragraph(c.location), g = lm.glyphRange(forCharacterRange: NSRange(location: c.location + 1, length: max(0, para.length - 1)), actualCharacterRange: nil)
            guard g.length > 0, t > Self.tickPart else { continue }
            var rows: [NSRect] = []
            lm.enumerateLineFragments(forGlyphRange: g) { frag, _, _, lineGlyphs, _ in
                // cross out words only, not the spaces or line break after them
                var chars = lm.characterRange(forGlyphRange: NSIntersectionRange(lineGlyphs, g), actualGlyphRange: nil)
                while chars.length > 0, let u = Unicode.Scalar(self.ns.character(at: NSMaxRange(chars) - 1)), CharacterSet.whitespacesAndNewlines.contains(u) { chars.length -= 1 }
                guard chars.length > 0 else { return }
                let part = lm.glyphRange(forCharacterRange: chars, actualCharacterRange: nil), box = lm.boundingRect(forGlyphRange: part, in: tc)
                if box.width > 2 { rows.append(NSRect(x: box.minX, y: frag.minY, width: box.width, height: frag.height)) }
            }
            var left = (t - Self.tickPart) / (1 - Self.tickPart) * CGFloat(max(1, rows.count))
            ink.withAlphaComponent(0.75).setStroke()
            for (i, row) in rows.enumerated() where left > 0 {
                let y = row.minY + row.height * 0.60, l = Self.penLine(from: NSPoint(x: row.minX - 1, y: y + 0.8), to: NSPoint(x: row.maxX + 1, y: y - 0.8), seed: c.paragraph * 7 + i, progress: min(1, left))
                l.lineWidth = 1.4; l.stroke(); left -= 1
            }
        }

        if editing, caretOn, sel.length == 0 {
            var r = NSRect(x: 0, y: 0, width: 0, height: fontSize * 1.42)
            if sel.location == ns.length, lm.extraLineFragmentTextContainer != nil, ns.length == 0 || ns.character(at: ns.length - 1) == 10 { r = lm.extraLineFragmentRect }
            else if ns.length > 0 {
                let atEnd = sel.location >= ns.length || ns.character(at: sel.location) == 10
                let i = atEnd ? max(0, sel.location - 1) : sel.location
                if atEnd, sel.location > 0, ns.character(at: i) != 10 {
                    let g = lm.glyphRange(forCharacterRange: NSRange(location: i, length: 1), actualCharacterRange: nil)
                    let b = lm.boundingRect(forGlyphRange: g, in: tc)
                    let isMark = Mark.isMark(ns.character(at: i))
                    r = NSRect(x: isMark ? Self.indent * (0.5 + 0.5 * fontSize / 17) : b.maxX, y: b.minY, width: 0, height: b.height)
                } else {
                    let g = lm.glyphIndexForCharacter(at: min(sel.location, ns.length - 1)), f = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
                    r = NSRect(x: f.minX + lm.location(forGlyphAt: g).x, y: f.minY, width: 0, height: f.height)
                }
            }
            ink.setStroke()
            let c = Self.penLine(from: NSPoint(x: r.minX + 0.6, y: r.minY + r.height * 0.22), to: NSPoint(x: r.minX + 0.2, y: r.minY + r.height * 0.92), seed: 2, progress: 1)
            c.lineWidth = 1.3; c.stroke()
        }
        return ctx
    }
}
