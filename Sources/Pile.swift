import AppKit
import simd

/// Several notes held in one hand: they gather into a small stack under the pointer, and spread
/// out again into the same arrangement where they are let go.
final class Pile: NSObject {
    private struct Sheet {
        let note: NoteController
        let home: SIMD2<Double>         // centre of the paper before it was picked up
        var at: SIMD2<Double>, speed = SIMD2<Double>(0, 0)
        var target: SIMD2<Double>
        let nudge: SIMD2<Double>, turn: Float
        var delay = 0.0
    }
    static let small: Float = 0.6
    private var sheets: [Sheet]
    private let grabbedAt: SIMD2<Double>
    private var mouse: SIMD2<Double>
    private var spreading = false
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private let settled: () -> Void

    /// `notes[0]` is the one under the pointer and lies on top.
    init(_ notes: [NoteController], mouse p: NSPoint, settled: @escaping () -> Void) {
        grabbedAt = SIMD2(Double(p.x), Double(p.y)); mouse = grabbedAt; self.settled = settled
        sheets = notes.enumerated().map { i, n in
            let f = n.paperFrame, c = SIMD2(Double(f.midX), Double(f.midY)), now = n.currentPaper
            n.view.stopSliding()
            let a = Double(i) * 2.4 + 0.6, r = i == 0 ? 0 : 3.5 + Double(min(i, 5)) * 1.3
            return Sheet(note: n, home: c, at: SIMD2(Double(now.midX), Double(now.midY)), target: c, nudge: SIMD2(cos(a) * r, sin(a) * r - Double(min(i, 6)) * 1.5),
                         turn: i == 0 ? -0.02 : Float(sin(a * 1.7)) * 0.13)
        }
        super.init()
        for s in sheets.reversed() { s.note.busy = true; s.note.held(true); s.note.view.gather(scale: Self.small, turn: s.turn) }
        link = notes[0].view.displayLink(target: self, selector: #selector(tick(_:)))
        link!.add(to: .main, forMode: .common)
    }

    var notes: [NoteController] { sheets.map(\.note) }
    func move(to p: NSPoint) { mouse = SIMD2(Double(p.x), Double(p.y)) }

    /// Lets go: the arrangement moves as a whole, and stays on the screen as a whole.
    /// `straighten` may shift it a little so it lines up with the notes around it.
    func spread(on screen: NSScreen, straighten: ([NSRect]) -> (x: CGFloat?, y: CGFloat?) = { _ in (nil, nil) }) {
        var d = mouse - grabbedAt
        let v = screen.visibleFrame, h = Double(Note.side) / 2 + 6
        let lo = sheets.reduce(SIMD2(1e9, 1e9)) { simd_min($0, $1.home) }, hi = sheets.reduce(SIMD2(-1e9, -1e9)) { simd_max($0, $1.home) }
        func fit(_ d: Double, _ lo: Double, _ hi: Double, _ a: Double, _ b: Double) -> Double { hi - lo > b - a ? d : min(max(d, a - lo), b - hi) }
        d.x = fit(d.x, lo.x, hi.x, v.minX + h, v.maxX - h); d.y = fit(d.y, lo.y, hi.y, v.minY + h, v.maxY - h)
        let more = straighten(sheets.map { NSRect(x: $0.home.x + d.x - Note.side / 2, y: $0.home.y + d.y - Note.side / 2, width: Note.side, height: Note.side) })
        d += SIMD2(Double(more.x ?? 0), Double(more.y ?? 0))
        for i in sheets.indices {
            sheets[i].target = sheets[i].home + d; sheets[i].delay = 0.001 + Double(i) * 0.03
            sheets[i].note.settle(at: NSPoint(x: sheets[i].target.x - Note.side / 2, y: sheets[i].target.y - Note.side / 2))
        }
        spreading = true
    }

    /// Hands the notes over to be thrown away, from where they are now.
    func drop() -> [NoteController] {
        link?.invalidate(); link = nil
        sheets.forEach { $0.note.busy = false }
        return notes
    }

    @objc private func tick(_ l: CADisplayLink) {
        step(last == 0 ? 1.0 / 60 : min(1.0 / 20, l.timestamp - last)); last = l.timestamp
    }

    func step(_ dt: Double) {
        let top = sheets[0]
        var moving = false
        for i in sheets.indices {
            if spreading {
                if sheets[i].delay > 0 { sheets[i].delay -= dt; moving = true; if sheets[i].delay > 0 { continue }; sheets[i].note.view.gather(scale: 1, turn: 0) }
            } else {
                // the pointer keeps holding the same spot on the shrunken sheet
                let grip = (top.home - grabbedAt) * Double(top.note.view.scale)
                sheets[i].target = mouse + grip + sheets[i].nudge
                if i == 0 { sheets[0].at = sheets[0].target; place(0); continue }
            }
            // sheets further down follow a little later
            let k = spreading ? 210.0 : 420.0 / (1 + Double(i) * 0.16), c = 2 * sqrt(k) * (spreading ? 0.78 : 0.92)
            for _ in 0..<4 { let h = dt / 4; sheets[i].speed += ((sheets[i].target - sheets[i].at) * k - sheets[i].speed * c) * h; sheets[i].at += sheets[i].speed * h }
            if simd_length(sheets[i].target - sheets[i].at) > 0.3 || simd_length(sheets[i].speed) > 4 { moving = true } else { sheets[i].at = sheets[i].target }
            place(i)
        }
        guard spreading, !moving else { return }
        link?.invalidate(); link = nil
        for s in sheets { s.note.busy = false; s.note.held(false) }
        settled()
    }

    private func place(_ i: Int) { sheets[i].note.placeWindow(NSPoint(x: sheets[i].at.x - Note.side / 2, y: sheets[i].at.y - Note.side / 2)) }
}

/// Which notes are picked, by dragging a box on the desktop as with files, or by ⇧-clicking.
final class Picker {
    private unowned let desk: Desk
    private(set) var picked: [NoteController] = []
    private var timer: Timer?, fast = false
    private var press: Press?, idle = (at: NSPoint.zero, time: 0.0)
    private struct Press { var from: NSPoint, seen = CACurrentMediaTime(), onDesktop: Bool? = nil }   // nil until it is clear whose click it is

    init(desk: Desk) {
        self.desk = desk
        // Being told about clicks elsewhere needs the Input Monitoring permission. Looking at the
        // mouse button does not, and it is only worth looking while the desktop can be clicked.
        // Clicks on our own paper, tabs and menus are told to us, and look after themselves.
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in
            // a quick click in the empty margin can still land here; it was meant for the desktop
            let margin = (e.window?.contentView as? NoteView).map { $0.hitTest(e.locationInWindow) == nil } ?? false
            self?.press = Press(from: NSEvent.mouseLocation, onDesktop: margin ? nil : false); self?.watch()
            return e
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(appChanged), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        watch()
    }

    @objc private func appChanged() { watch(); look() }

    /// Looks at the mouse button now and then while Finder is in front or something waits for a click.
    func watch() {
        let on = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" || !picked.isEmpty || desk.raised || press != nil
        let quick = press != nil
        if on, timer != nil, fast == quick { return }
        timer?.invalidate(); timer = nil; fast = quick
        guard on else { return }
        let t = Timer(timeInterval: quick ? 1.0 / 60 : 0.1, repeats: true) { [weak self] _ in self?.look() }
        t.tolerance = quick ? 0 : 0.03
        RunLoop.main.add(t, forMode: .common); timer = t
    }

    private func look() {
        let p = NSEvent.mouseLocation, buttons = NSEvent.pressedMouseButtons & 3, now = CACurrentMediaTime()
        guard buttons != 0 else { idle = (p, now); if press != nil { press = nil; watch() }; return }
        if press == nil {
            // the pointer has moved a little since the button went down; the last look before that knows where from
            press = Press(from: now - idle.time < 0.2 ? idle.at : p); watch()
        }
        guard let from = press?.from else { return }
        if press?.onDesktop == nil {
            let over = NSApp.windows.filter { $0.isVisible && !$0.ignoresMouseEvents && $0.frame.contains(from) }
            if over.contains(where: { !($0.contentView is NoteView) && $0.level >= .statusBar }) { press?.onDesktop = false; return }   // our menu
            // on our paper: normally we are told about that click any moment now
            if now - press!.seen < 0.06, over.contains(where: { ($0.contentView as? NoteView)?.hitTest($0.convertPoint(fromScreen: from)) != nil }) { return }
            press?.onDesktop = buttons == 1 && Self.isDesktop(from)
            set([]); desk.raised = false
        }
        if press?.onDesktop == true, hypot(p.x - from.x, p.y - from.y) > 4 { box(from, p) }
    }

    func box(_ a: NSPoint, _ b: NSPoint) {
        let r = NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        set(desk.notes.filter { !$0.busy && $0.paperFrame.intersects(r) })
    }
    func toggle(_ c: NoteController) { set(contains(c) ? picked.filter { $0 !== c } : picked + [c]) }
    func contains(_ c: NoteController) -> Bool { picked.contains { $0 === c } }

    func set(_ new: [NoteController]) {
        guard new.map(ObjectIdentifier.init) != picked.map(ObjectIdentifier.init) else { return }
        let old = picked; picked = new
        for c in old where !contains(c) { c.view.pickedChanged(false) }
        for c in new where !old.contains(where: { $0 === c }) { c.view.pickedChanged(true) }
        for c in old + new { c.view.updateTabs() }
        watch()
    }
    /// The lowest picked note carries the tabs for the whole group.
    var carrier: NoteController? { picked.count > 1 ? picked.min { $0.note.y < $1.note.y } : nil }

    /// True when nothing but the desktop lies under the point.
    private static func isDesktop(_ p: NSPoint) -> Bool {
        guard let s = NSScreen.screens.first(where: { $0.frame.contains(p) }), s.visibleFrame.contains(p) else { return false }
        let q = CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - p.y)
        let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return !all.contains { w in
            guard let l = w[kCGWindowLayer as String] as? Int, (0..<20).contains(l), (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b) else { return false }
            return r.contains(q)
        }
    }
}
