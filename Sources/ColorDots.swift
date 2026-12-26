import AppKit

/// The paper colours as a row of dots in the menu, measured after the tags in Finder's menu:
/// 14 pt wide, 24 pt apart, a white tick on the one in use.
final class ColorDots: NSView {
    private let colors = NoteColor.allCases, chosen: NoteColor?, pick: (NoteColor) -> Void
    private var sizes: [Spring], under: Int?, link: CADisplayLink?, last: CFTimeInterval = 0
    private let left: CGFloat

    /// `ticks` tells whether other items in the menu have a tick, which moves their titles to the right.
    init(chosen: NoteColor?, ticks: Bool, pick: @escaping (NoteColor) -> Void) {
        self.chosen = chosen; self.pick = pick
        sizes = colors.map { _ in Spring(14) }
        if #available(macOS 26, *) { left = ticks ? 32 : 18 } else { left = 24 }
        super.init(frame: NSRect(x: 0, y: 0, width: left + CGFloat(colors.count) * 24 + 10, height: 24))
        autoresizingMask = .width
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .enabledDuringMouseDrag, .inVisibleRect], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(.radioGroup); setAccessibilityLabel("Paper")
        setAccessibilityChildren(colors.enumerated().map { i, c in
            let d = Dot(); d.press = { [weak self] in self?.choose(i) }
            d.setAccessibilityRole(.radioButton); d.setAccessibilityLabel(c.rawValue.capitalized); d.setAccessibilityValue(c == chosen ? 1 : 0)
            d.setAccessibilityParent(self); d.setAccessibilityFrameInParentSpace(cell(i))
            return d
        })
    }
    required init?(coder: NSCoder) { fatalError() }
    private final class Dot: NSAccessibilityElement {
        var press: () -> Void = {}
        override func accessibilityPerformPress() -> Bool { press(); return true }
    }

    private func cell(_ i: Int) -> NSRect { NSRect(x: left - 5 + CGFloat(i) * 24, y: 0, width: 24, height: 24) }
    private func index(_ e: NSEvent) -> Int? { let p = convert(e.locationInWindow, from: nil); return colors.indices.first { cell($0).contains(p) } }

    override var allowsVibrancy: Bool { false }     // the colours stay what they are on see-through menus
    override func draw(_ r: NSRect) {
        for (i, c) in colors.enumerated() {
            let b = cell(i), d = CGFloat(sizes[i].value), k = d / 14, o = NSRect(x: b.midX - d / 2, y: b.midY - d / 2, width: d, height: d)
            c.swatch.blended(withFraction: 0.35, of: c.swatch.shadow(withLevel: 0.45) ?? .black)!.setFill(); NSBezierPath(ovalIn: o).fill()
            c.swatch.setFill(); NSBezierPath(ovalIn: o.insetBy(dx: 1, dy: 1)).fill()
            guard c == chosen else { continue }
            let t = NSBezierPath(); t.lineWidth = 1.5 * k; t.lineCapStyle = .round; t.lineJoinStyle = .round
            t.move(to: NSPoint(x: b.midX - 3 * k, y: b.midY - 0.2 * k)); t.line(to: NSPoint(x: b.midX - 0.9 * k, y: b.midY - 2.9 * k)); t.line(to: NSPoint(x: b.midX + 3 * k, y: b.midY + 3.2 * k))
            NSColor.white.setStroke(); t.stroke()
        }
    }

    // MARK: mouse

    func hover(_ i: Int?) {
        guard i != under else { return }
        under = i
        for k in sizes.indices { sizes[k].stiffness = 600; sizes[k].damping = 34; sizes[k].target = k == i ? 18 : 14 }
        guard link == nil else { return }
        last = 0; link = displayLink(target: self, selector: #selector(tick(_:))); link!.add(to: .main, forMode: .common)
    }
    @objc private func tick(_ l: CADisplayLink) {
        let dt = Float(last == 0 ? 1.0 / 60 : min(1.0 / 20, l.timestamp - last)); last = l.timestamp
        for k in sizes.indices { sizes[k].step(dt) }
        needsDisplay = true
        if sizes.allSatisfy(\.resting) { l.invalidate(); link = nil }
    }
    override func viewDidMoveToWindow() { if window == nil { link?.invalidate(); link = nil } }
    override func mouseEntered(with e: NSEvent) { hover(index(e)) }
    override func mouseMoved(with e: NSEvent) { hover(index(e)) }
    override func mouseDragged(with e: NSEvent) { hover(index(e)) }
    override func mouseExited(with e: NSEvent) { hover(nil) }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func mouseDown(with e: NSEvent) { hover(index(e)) }
    override func mouseUp(with e: NSEvent) { if let i = index(e) { choose(i) } }
    func choose(_ i: Int) { enclosingMenuItem?.menu?.cancelTracking(); pick(colors[i]) }
}
