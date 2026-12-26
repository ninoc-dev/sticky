import AppKit
import simd

final class NotePanel: NSPanel {
    var mayBecomeKey = false
    override var canBecomeKey: Bool { mayBecomeKey }
    override var canBecomeMain: Bool { false }
    /// macOS would push a window away from the menu bar because of the empty margin around the paper.
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }
}

/// A spring that settles, for the paper's little movements.
struct Spring {
    var value: Float, target: Float, speed: Float = 0
    var stiffness: Float = 170, damping: Float = 17
    init(_ v: Float) { value = v; target = v }
    var resting: Bool { abs(value - target) < 0.002 && abs(speed) < 0.01 }
    mutating func step(_ dt: Float) {
        for _ in 0..<4 { let h = dt / 4; speed += ((target - value) * stiffness - speed * damping) * h; value += speed * h }
        if resting { value = target; speed = 0 }
    }
}

/// One note stuck on the desktop.
final class NoteController: NSObject, NSWindowDelegate {
    static let margin = NSEdgeInsets(top: 34, left: 44, bottom: 58, right: 44)
    static let desk = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)

    private(set) var note: Note
    let window: NotePanel
    let view: NoteView
    private(set) var editing = false
    unowned let desk: Desk
    var busy = false
    private var held = false
    private var carried = false
    private var straight: (x: CGFloat?, y: CGFloat?) = (nil, nil)   // where a drag is snapped to

    init(_ note: Note, desk: Desk) {
        self.note = note; self.desk = desk
        let m = Self.margin, s = Note.side
        window = NotePanel(contentRect: NSRect(x: note.x - m.left, y: note.y - m.bottom, width: s + m.left + m.right, height: s + m.top + m.bottom),
                           styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        view = NoteView(frame: NSRect(origin: .zero, size: window.frame.size), scale: window.backingScaleFactor)
        super.init()
        window.isOpaque = false; window.backgroundColor = .clear; window.hasShadow = false
        window.isReleasedWhenClosed = false; window.hidesOnDeactivate = false; window.isFloatingPanel = false
        updateLevel(); window.animationBehavior = .none; window.isMovable = false
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        window.delegate = self; window.contentView = view
        window.title = "Sticky note"
        view.controller = self
        view.text.contents = note.text
        view.text.changed = { [weak self] in self?.textChanged() }
        view.text.finished = { [weak self] in self?.stopEditing(giveBackKeyboard: true) }
        view.text.toss = { [weak self] in self?.toss() }
        view.load()
    }

    var paperFrame: NSRect { NSRect(x: note.x, y: note.y, width: Note.side, height: Note.side) }
    var screen: NSScreen { NSScreen.screens.max { a, b in area(a) < area(b) } ?? NSScreen.main! }
    private func area(_ s: NSScreen) -> CGFloat { let r = s.frame.intersection(paperFrame); return r.width * r.height }

    func move(to p: NSPoint) { view.stopSliding(); settle(at: p); placeWindow(p) }
    /// The note belongs to its new place at once, and the paper slides there.
    func glide(to p: NSPoint, after delay: Float = 0) {
        let now = currentPaper.origin
        settle(at: p); view.slide(from: NSPoint(x: now.x - p.x, y: now.y - p.y), after: delay)
    }
    /// Follows the hand. While snapping, the paper slides over to a straight place near by and stays
    /// there until the hand has gone further.
    func drag(to p: NSPoint, snapping: Bool) {
        let s = snapping ? desk.snap(self, at: p) : (x: nil, y: nil)
        let goal = NSPoint(x: s.x ?? p.x, y: s.y ?? p.y), now = currentPaper.origin
        func same(_ a: CGFloat?, _ b: CGFloat?) -> Bool { a == nil ? b == nil : b.map { abs($0 - a!) < 0.5 } ?? false }
        let newX = !same(s.x, straight.x), newY = !same(s.y, straight.y)
        settle(at: goal)
        if newX || newY {
            view.slide(fromX: newX ? now.x - goal.x : nil, y: newY ? now.y - goal.y : nil)
            if newX && s.x != nil || newY && s.y != nil { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        }
        straight = s
        placeWindow(view.slidPlace(goal))
    }
    func dragEnded() { straight = (nil, nil) }
    /// Where the note belongs, as opposed to where its window is while it is being carried.
    func settle(at p: NSPoint) { note.x = p.x; note.y = p.y }
    func placeWindow(_ p: NSPoint) {
        window.setFrameOrigin(NSPoint(x: p.x - Self.margin.left, y: p.y - Self.margin.bottom))
    }

    func show() { view.redraw(); window.orderFrontRegardless(); view.reach() }

    private func textChanged() {
        if note.text != view.text.contents { note.text = view.text.contents; desk.changed() }
        view.inkDirty = true; view.updateTabs(); view.wake()
    }

    func setColor(_ c: NoteColor) { note.color = c; UserDefaults.standard.set(c.rawValue, forKey: "color"); desk.changed(); view.wake() }

    // MARK: editing

    /// `held` keeps a brand new note above other windows until it has been written.
    func startEditing(held: Bool = false) {
        guard !busy else { return }
        editing = true
        self.held = held; updateLevel()
        window.mayBecomeKey = true
        window.orderFrontRegardless(); window.makeKey(); window.makeFirstResponder(view.text)
        view.editingChanged()
    }

    func stopEditing(giveBackKeyboard: Bool = false) {
        guard editing else { return }
        editing = false
        view.text.setSelectedRange(NSRange(location: (view.text.string as NSString).length, length: 0))
        window.makeFirstResponder(nil); window.mayBecomeKey = false
        held = false; updateLevel()
        if giveBackKeyboard && window.isKeyWindow { window.orderOut(nil); window.orderFrontRegardless() }
        view.editingChanged()
        desk.changed()
    }
    /// On the desk under everything, unless it is being written for the first time or all notes are shown.
    func updateLevel() { window.level = carried ? .statusBar : held || desk.raised ? .floating : Self.desk }
    /// A note in the hand is above everything, also above the Dock with its Trash.
    func held(_ on: Bool) { carried = on; updateLevel(); if on { window.orderFrontRegardless() } }
    /// The paper as it is right now, wherever it is being carried.
    var currentPaper: NSRect { NSRect(x: window.frame.minX + Self.margin.left, y: window.frame.minY + Self.margin.bottom, width: Note.side, height: Note.side) }
    func windowDidResignKey(_ n: Notification) { stopEditing() }
    func windowDidChangeBackingProperties(_ n: Notification) { view.setScale(window.backingScaleFactor) }

    // MARK: life of the paper

    /// Still crumpled, and not being smoothed right now.
    var needsSmoothing: Bool { note.relief > Note.ironed && !view.isIroning }
    func smoothOut(after delay: Float = 0) {
        guard needsSmoothing, !busy else { return }
        view.iron(after: delay) { [weak self] in
            guard let self else { return }
            note.relief = Note.ironed; desk.changed(); view.updateTabs()
        }
        view.updateTabs()
    }

    func toss() { desk.toss([self]) }

    /// Gets ready to be thrown; nil when the note is already on its way.
    func letGo() -> PaperScene? {
        guard !busy else { return nil }
        busy = true
        stopEditing(giveBackKeyboard: true)
        view.stopSliding(); view.hideTabs(); _ = view.freshInk()
        return view.scene()
    }
    /// The throw failed: back to the desk as if nothing happened.
    func comeBack() {
        busy = false; held(false); view.gather(scale: 1, turn: 0); placeWindow(NSPoint(x: note.x, y: note.y)); view.updateTabs(); show()
    }
}

/// Draws the note and handles the mouse.
final class NoteView: NSView {
    weak var controller: NoteController?
    let text = NoteTextView.make()
    private let layerMetal: CAMetalLayer
    private var ink: MTLTexture?
    var inkDirty = true
    private var link: CADisplayLink?
    private var lastTime: CFTimeInterval = 0
    private var curl = Spring(1), lift = Spring(0), height = Spring(0)
    private var size = Spring(1), turn = Spring(0)
    private var slideX = NoteView.slider, slideY = NoteView.slider, slideDelay: Float = 0   // how far the paper is from where it belongs
    private static var slider: Spring { var s = Spring(0); s.stiffness = 260; s.damping = 28; return s }
    var scale: Float { size.value }
    private var ironing: (Float, () -> Void)?
    private var caret: Timer?
    private var hovering = false
    private var margin: Timer?
    private var tabs: [Tab] = []

    private final class Tab {
        let layer = CALayer(), action: () -> Void, name: String, size: NSSize
        var out = Spring(0), x = Spring(0), tilt: CGFloat = 0
        init(_ name: String, _ size: NSSize, _ action: @escaping () -> Void) { self.name = name; self.size = size; self.action = action }
    }

    init(frame: NSRect, scale: CGFloat) {
        layerMetal = PaperRenderer.layer(scale: scale)
        super.init(frame: frame)
        wantsLayer = true
        layerMetal.frame = bounds; layerMetal.zPosition = 1
        layer!.addSublayer(layerMetal); setScale(scale)
        let m = NoteController.margin, i = NoteTextView.inset, a = NoteTextView.area
        text.frame = NSRect(x: m.left + i.x, y: m.bottom + Note.side - i.y - a.height, width: a.width, height: a.height)
        addSubview(text)
        text.ticked = { [weak self] _ in self?.wake() }
        text.full = { [weak self] in self?.curl.speed += 9; self?.wake() }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseEnteredAndExited, .mouseMoved, .cursorUpdate], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { fatalError() }

    func load() { updateTabs(animated: false); setAccessibilityLabel("Sticky note: " + (controller?.note.title ?? "")) }
    func setScale(_ s: CGFloat) {
        layerMetal.contentsScale = s
        layerMetal.drawableSize = CGSize(width: bounds.width * s, height: bounds.height * s)
        inkDirty = true; if window != nil { redraw() }
    }
    private var paper: NSRect { NSRect(x: NoteController.margin.left, y: NoteController.margin.bottom, width: Note.side, height: Note.side) }

    // MARK: drawing

    func scene() -> PaperScene {
        var s = PaperScene(); let m = NoteController.margin
        guard let n = controller?.note else { return s }
        s.pose.variant = n.variant; s.pose.relief = n.relief; s.pose.curl = max(0.05, curl.value); s.pose.lift = max(0, lift.value)
        if let (t, _) = ironing { s.pose.relief = Note.ironed; s.pose.reliefBelow = n.relief; s.pose.wipe = -0.15 + 1.3 * smooth(0, 1, t) }
        s.color = n.color.paper; s.side = Float(Note.side) * size.value
        if turn.value != 0 { s.rotation = simd_quatf(angle: turn.value, axis: SIMD3(0, 0, 1)) }
        s.height = max(0, height.value)
        s.center = SIMD2(Float(m.left + Note.side / 2), Float(m.top + Note.side / 2)); s.ink = ink
        return s
    }

    func redraw() {
        if inkDirty || ink == nil { ink = PaperRenderer.shared.upload(text.render(editing: controller?.editing ?? false)); inkDirty = false }
        PaperRenderer.shared.draw([scene()], on: layerMetal, points: bounds.size)
    }
    func freshInk() -> MTLTexture { text.strokes.removeAll(); ink = PaperRenderer.shared.upload(text.render(editing: false)); inkDirty = false; return ink! }

    /// Runs the display link only while something moves; a resting note costs nothing.
    func wake() {
        guard link == nil else { return }
        lastTime = 0
        link = displayLink(target: self, selector: #selector(tick(_:)))
        link!.add(to: .main, forMode: .common)
    }

    @objc private func tick(_ l: CADisplayLink) {
        let dt = Float(lastTime == 0 ? 1.0 / 60 : min(1.0 / 20, l.timestamp - lastTime)); lastTime = l.timestamp
        curl.step(dt); lift.step(dt); height.step(dt); size.step(dt); turn.step(dt)
        var moving = !(curl.resting && lift.resting && height.resting && size.resting && turn.resting)
        if isSliding {
            if slideDelay > 0 { slideDelay -= dt } else { slideX.step(dt); slideY.step(dt) }
            if let c = controller { c.placeWindow(slidPlace(NSPoint(x: c.note.x, y: c.note.y))) }
            if isSliding { moving = true } else { reach() }
        }
        for (k, v) in text.strokes {
            let n = v + CGFloat(dt) / 0.42, line = NoteTextView.tickPart
            if v <= line, n > line, text.hasWords(k) { Sound.pen.play() }     // the tick itself is silent, only the line is heard
            text.strokes[k] = n >= 1 ? nil : n; inkDirty = true; moving = true
        }
        if let (t, done) = ironing {
            let n = t + dt / 0.95
            if n >= 1 { done(); ironing = nil } else { ironing = (n, done) }
            moving = true
        }
        for t in tabs { t.out.step(dt); t.x.step(dt); if !(t.out.resting && t.x.resting) { moving = true } }
        tabs.removeAll { if $0.out.target == 0 && $0.out.resting { $0.layer.removeFromSuperlayer(); return true }; return false }
        placeTabs(); redraw()
        if !moving { l.invalidate(); link = nil }
    }

    func editingChanged() {
        caret?.invalidate(); caret = nil
        let on = controller?.editing ?? false
        text.caretOn = on; inkDirty = true
        if on { caret = Timer.scheduledTimer(withTimeInterval: 0.53, repeats: true) { [weak self] _ in
            guard let self else { return }
            text.caretOn.toggle(); inkDirty = true; if link == nil { redraw() }
        } }
        updateCurl(); window?.invalidateCursorRects(for: self); wake()
    }

    var isSliding: Bool { !(slideX.resting && slideY.resting) }
    func slidPlace(_ p: NSPoint) -> NSPoint { NSPoint(x: p.x + CGFloat(slideX.value), y: p.y + CGFloat(slideY.value)) }
    func slide(from d: NSPoint, after delay: Float) { slide(fromX: d.x, y: d.y); slideDelay = delay }
    func slide(fromX x: CGFloat?, y: CGFloat?) {
        slideDelay = 0
        if let x { slideX.value = Float(x) }; if let y { slideY.value = Float(y) }
        wake()
    }
    func stopSliding() { slideX = Self.slider; slideY = Self.slider; slideDelay = 0 }

    var isMoving: Bool { !(curl.resting && lift.resting && height.resting) }
    func press() { height.value = 14; height.target = 0; lift.value = 0.25; lift.target = 0; curl.speed += 6; Sound.stick.play(); wake() }
    func lookUp() { lift.speed += 2.2; curl.speed += 5; wake() }
    var isIroning: Bool { ironing != nil }
    /// With a delay the hand gets to this note a little later; the sound belongs to the first one.
    func iron(after delay: Float = 0, _ done: @escaping () -> Void) { if delay == 0 { Sound.smooth.play() }; ironing = (-delay / 0.95, done); wake() }
    private var picked = false
    private func updateCurl() {
        curl.target = picked ? 1.6 : hovering && controller?.editing != true ? 1.35 : 1
        lift.target = picked ? 0.26 : 0; height.target = picked ? 7 : 0
    }
    /// A picked note comes half off the desk.
    func pickedChanged(_ on: Bool) { picked = on; updateCurl(); wake() }

    /// Becomes a sheet in a pile (small, a bit askew), or a note of its own again.
    func gather(scale: Float, turn t: Float) {
        size.stiffness = 230; size.damping = scale < 1 ? 26 : 23; turn.stiffness = 200; turn.damping = 20
        size.target = scale; turn.target = t
        if scale < 1 { hideTabs(); lift.target = 0.1; height.target = 6; curl.target = 1.2 } else { updateCurl(); updateTabs() }
        wake()
    }

    // MARK: paper tabs under the note

    func updateTabs(animated: Bool = true) {
        guard let c = controller, !c.busy else { return }
        var want: [(String, () -> Void)] = []
        let picker = c.desk.picker, picked = picker.picked
        if picked.count > 1, picker.contains(c) {
            // the actions ask again who is picked, because a tab can outlive a change of the selection
            if picker.carrier === c {
                if c.desk.canTidy { want.append(("tidy \(picked.count)", { [weak c] in c?.desk.tidyPicked() })) }
                let n = picked.filter(\.needsSmoothing).count
                if n > 0 { want.append((n == picked.count ? "smooth all \(n)" : "smooth \(n)", { [weak c] in c?.desk.smoothPicked() })) }
                want.append(("toss all \(picked.count)", { [weak c] in if let d = c?.desk { d.toss(d.picker.picked) } }))
            }
        } else {
            if c.needsSmoothing { want.append(("smooth out", { [weak c] in c?.smoothOut() })) }
            if c.note.isDone { want.append(("done, toss it!", { [weak c] in c?.toss() })) }
        }
        for t in tabs { t.out.target = want.contains { $0.0 == t.name } ? 1 : 0 }
        // side by side in this order; a tab on its way out keeps its place, the others slide over
        var row: [Tab] = []
        for (i, (name, action)) in want.enumerated() {
            if let t = tabs.first(where: { $0.name == name }) { row.append(t); continue }
            let t = Self.makeTab(name, scale: layerMetal.contentsScale, action)
            t.tilt = i % 2 == 0 ? -0.018 : 0.022
            layer!.insertSublayer(t.layer, below: layerMetal)
            t.out.target = 1; if !animated { t.out.value = 1 }
            tabs.append(t); row.append(t)
        }
        let gap: CGFloat = 5, all = row.reduce(-gap) { $0 + $1.size.width + gap }
        var x = row.count == 1 ? paper.minX + 14 : paper.midX - all / 2
        for t in row { t.x.target = Float(x); if t.x.value == 0 { t.x.value = Float(x) }; x += t.size.width + gap }
        placeTabs()
        if tabs.contains(where: { !($0.out.resting && $0.x.resting) }) { wake() }
    }
    var tabPlaces: [(name: String, at: NSPoint)] { tabs.filter { $0.out.target == 1 }.map { ($0.name, NSPoint(x: frame(of: $0).midX, y: frame(of: $0).minY + 8)) } }
    func hideTabs() { tabs.forEach { $0.layer.removeFromSuperlayer() }; tabs = [] }

    private func frame(of t: Tab) -> NSRect {
        NSRect(x: CGFloat(t.x.value), y: paper.minY + 6 - (t.size.height - 4) * CGFloat(t.out.value), width: t.size.width, height: t.size.height)
    }
    private func placeTabs() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for t in tabs {
            let r = frame(of: t)
            t.layer.position = NSPoint(x: r.midX, y: r.midY)
            t.layer.setAffineTransform(CGAffineTransform(rotationAngle: t.tilt))
        }
        CATransaction.commit()
    }

    private static func makeTab(_ name: String, scale: CGFloat, _ action: @escaping () -> Void) -> Tab {
        let font = NSFont(name: "ChalkboardSE-Light", size: 12.5) ?? .systemFont(ofSize: 12)
        let at: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor(srgbRed: 0.27, green: 0.22, blue: 0.16, alpha: 0.95)]
        let w = ceil((name as NSString).size(withAttributes: at).width), size = NSSize(width: w + 18, height: 34)
        let t = Tab(name, size, action)
        let im = NSImage(size: size, flipped: false) { r in
            NSGradient(colors: [NSColor(srgbRed: 0.96, green: 0.94, blue: 0.88, alpha: 1), NSColor(srgbRed: 0.995, green: 0.985, blue: 0.95, alpha: 1)])!.draw(in: r, angle: -90)
            (name as NSString).draw(at: NSPoint(x: 9, y: 4), withAttributes: at)
            return true
        }
        t.layer.bounds = NSRect(origin: .zero, size: size); t.layer.contentsScale = scale
        t.layer.contents = im.layerContents(forContentsScale: scale)
        t.layer.shadowColor = .black; t.layer.shadowOpacity = 0.28; t.layer.shadowRadius = 2.5; t.layer.shadowOffset = CGSize(width: 0.5, height: -1.5)
        t.layer.shadowPath = CGPath(rect: t.layer.bounds, transform: nil)
        return t
    }
    private func tab(at p: NSPoint) -> Tab? { tabs.first { $0.out.target == 1 && frame(of: $0).contains(p) && !paper.contains(p) } }

    // MARK: mouse

    override func hitTest(_ p: NSPoint) -> NSView? {
        let q = superview.map { convert(p, from: $0) } ?? p
        if controller?.editing == true, text.frame.contains(q) { return text }
        return paper.contains(q) || tab(at: q) != nil ? self : nil
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with e: NSEvent) { reach() }
    override func mouseMoved(with e: NSEvent) { reach() }
    override func mouseExited(with e: NSEvent) { reach() }
    /// The empty margin around the paper belongs to the desktop: clicks there go to what lies below.
    func reach() {
        guard let w = window else { return }
        let p = w.convertPoint(fromScreen: NSEvent.mouseLocation), over = paper.contains(p)
        let through = bounds.contains(p) && hitTest(p) == nil
        if w.ignoresMouseEvents != through {
            w.ignoresMouseEvents = through
            // a window that lets clicks through is not told when the pointer comes back, so it looks for itself
            margin?.invalidate(); margin = nil
            if through { let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] t in if let self { reach() } else { t.invalidate() } }; t.tolerance = 0.01; RunLoop.main.add(t, forMode: .common); margin = t }
        }
        if over != hovering { hovering = over; updateCurl(); wake() }
    }
    override func resetCursorRects() {
        if controller?.editing == true { addCursorRect(text.frame, cursor: .iBeam) }
    }

    override func mouseDown(with e: NSEvent) {
        guard let c = controller, let w = window, !c.busy else { return }
        let p = convert(e.locationInWindow, from: nil)
        if let t = tab(at: p) { t.action(); return }
        let from = NSEvent.mouseLocation, home = NSPoint(x: c.note.x, y: c.note.y)
        var dragging = false, pile: Pile?, origin = home, command = -1.0
        let desk = c.desk, add = !e.modifierFlags.intersection([.shift, .command]).isEmpty
        // ⌘ counts a moment longer, so it does not matter which is let go first, the key or the button
        func snapping() -> Bool {
            let now = CACurrentMediaTime()
            if NSEvent.modifierFlags.contains(.command) { command = now }
            return now - command < 0.2
        }
        while true {
            // ⌘ can also be pressed while the hand holds still, and nobody tells us
            let n = w.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: dragging ? Date(timeIntervalSinceNow: 1.0 / 30) : .distantFuture, inMode: .eventTracking, dequeue: true)
            let m = NSEvent.mouseLocation, d = NSPoint(x: m.x - from.x, y: m.y - from.y)
            if n?.type == .leftMouseUp { break }
            if !dragging, hypot(d.x, d.y) > 3 {
                dragging = true; origin = c.currentPaper.origin
                if e.modifierFlags.contains(.shift), !desk.picker.contains(c) { desk.picker.toggle(c) }
                if desk.picker.contains(c), desk.picker.picked.count > 1 { pile = desk.pickUp(c, at: from) }
                else { if !desk.picker.contains(c) { desk.picker.set([]) }; lift.target = 0.32; height.target = 7; curl.target = 1.5; c.held(true); wake() }
            }
            let snap = snapping()
            if let pile { pile.move(to: m) } else if dragging { c.drag(to: NSPoint(x: origin.x + d.x, y: origin.y + d.y), snapping: snap) }
        }
        if let pile { desk.letGo(pile, at: NSEvent.mouseLocation, snapping: snapping()); return }
        if dragging {
            c.dragEnded()
            if desk.isBin(NSEvent.mouseLocation) { c.settle(at: home); c.toss(); return }
            c.held(false); updateCurl(); Sound.stick.play(); desk.changed(); wake(); return
        }
        if add { desk.picker.toggle(c); return }
        desk.picker.set([])
        let q = text.convert(p, from: self)
        if let i = text.mark(at: q), !c.note.text.dropFirst().isEmpty { text.toggle(at: i); return }
        if !c.editing {
            c.startEditing()
            let i = text.characterIndexForInsertion(at: q)
            text.setSelectedRange(NSRange(location: min(i, (text.string as NSString).length), length: 0))
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let c = controller else { return nil }
        let m = NSMenu()
        func add(_ title: String, _ key: String = "", _ mods: NSEvent.ModifierFlags = [], on: Bool = false, to menu: NSMenu? = nil, _ f: @escaping () -> Void) {
            let i = ActionItem(title, key, f); i.keyEquivalentModifierMask = mods; i.state = on ? .on : .off; (menu ?? m).addItem(i)
        }
        add("New Note", "n", [.control, .option]) { c.desk.newNote() }
        let picked = c.desk.picker.picked, group = picked.count > 1 && c.desk.picker.contains(c), those = group ? picked : [c]
        let row = NSMenuItem(title: "Paper", action: nil, keyEquivalent: ""); m.addItem(row)
        m.addItem(.separator())
        if group, c.desk.canTidy { add("Tidy Up \(picked.count) Notes") { c.desk.tidyPicked() } }
        let flat = those.filter(\.needsSmoothing).count
        if flat > 0 { add(flat == 1 ? "Smooth Out" : "Smooth Out \(flat) Notes") { if group { c.desk.smoothPicked() } else { c.smoothOut() } } }
        if group { add("Crumple and Throw Away \(picked.count) Notes") { c.desk.toss(picked) } }
        else { add("Crumple and Throw Away", "\u{8}", .command) { c.toss() } }
        m.addItem(.separator())
        c.desk.addSettings(to: m)
        row.view = ColorDots(chosen: those.allSatisfy { $0.note.color == c.note.color } ? c.note.color : nil, ticks: m.items.contains { $0.state == .on }) { k in those.forEach { $0.setColor(k) } }
        return m
    }
}

final class ActionItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, _ key: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: key); target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}
