import AppKit

/// A little pad of notes in the menu bar. Click tears one off, right click opens the menu.
final class MenuBar: NSObject {
    private unowned let desk: Desk
    private var item: NSStatusItem?

    init(desk: Desk) { self.desk = desk; super.init(); refresh() }

    var visible: Bool {
        get { !UserDefaults.standard.bool(forKey: "hideIcon") }
        set { UserDefaults.standard.set(!newValue, forKey: "hideIcon"); refresh() }
    }

    private func refresh() {
        if !visible { if let item { NSStatusBar.system.removeStatusItem(item) }; item = nil; return }
        guard item == nil else { return }
        let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength), b = i.button!
        b.image = Self.icon(18); b.toolTip = "New sticky note"; b.setAccessibilityLabel("Sticky")
        b.target = self; b.action = #selector(clicked); b.sendAction(on: [.leftMouseUp, .rightMouseUp])
        item = i
    }

    @objc private func clicked() {
        let e = NSApp.currentEvent
        if e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true {
            item?.menu = menu(); item?.button?.performClick(nil); item?.menu = nil
        } else { tearOff() }
    }

    var place: NSRect {
        guard let b = item?.button, let w = b.window else { return .zero }
        return w.convertToScreen(b.convert(b.bounds, to: nil))
    }

    func tearOff() {
        let r = place
        r == .zero ? desk.newNote() : desk.newNote(from: NSPoint(x: r.midX, y: r.midY))
    }

    func menu() -> NSMenu {
        let m = NSMenu()
        let new = ActionItem("New Note", "n") { [weak self] in self?.tearOff() }; new.keyEquivalentModifierMask = [.control, .option]
        m.addItem(new)
        let show = ActionItem(desk.raised ? "Put Notes Back" : "Show Notes", "") { [desk] in desk.raised.toggle() }
        show.isEnabled = desk.hasNotes; m.autoenablesItems = false; m.addItem(show)
        let n = desk.lastThrownCount
        let back = ActionItem(n > 1 ? "Return Last \(n) Thrown Notes" : "Return Last Thrown Note", "z") { [desk] in desk.returnLastThrown() }
        back.keyEquivalentModifierMask = [.control, .option]; back.isEnabled = n > 0; m.addItem(back)
        m.addItem(.separator())
        desk.addSettings(to: m)
        return m
    }

    /// Two sheets of the pad, the top one with its corner coming up.
    static func icon(_ s: CGFloat) -> NSImage {
        let im = NSImage(size: NSSize(width: s, height: s), flipped: true) { _ in
            let k = s / 18; NSColor.black.setStroke(); NSColor.black.setFill()
            func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x * k, y: y * k) }
            let top = NSBezierPath(); top.lineWidth = 1.3 * k; top.lineJoinStyle = .round; top.lineCapStyle = .round
            top.move(to: p(2.6, 2.4)); top.line(to: p(15.4, 2.4)); top.line(to: p(15.4, 9.6))
            top.curve(to: p(9.8, 13.6), controlPoint1: p(14.9, 11.8), controlPoint2: p(12.6, 13.4))
            top.line(to: p(2.6, 13.6)); top.close(); top.stroke()
            // underside of the lifted corner
            let fold = NSBezierPath(); fold.move(to: p(15.4, 9.6))
            fold.curve(to: p(10.6, 9.9), controlPoint1: p(13.8, 10.3), controlPoint2: p(12.2, 10.3))
            fold.curve(to: p(9.8, 13.6), controlPoint1: p(11.0, 11.2), controlPoint2: p(10.7, 12.6))
            fold.curve(to: p(15.4, 9.6), controlPoint1: p(12.6, 13.4), controlPoint2: p(14.9, 11.8)); fold.close(); fold.fill()
            let under = NSBezierPath(); under.lineWidth = 1.3 * k; under.lineCapStyle = .round; under.lineJoinStyle = .round
            under.move(to: p(3.4, 16.0)); under.line(to: p(15.4, 16.0)); under.line(to: p(15.4, 13.2)); under.stroke()
            return true
        }
        im.isTemplate = true
        return im
    }
}
