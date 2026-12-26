import AppKit

/// `STICKY_TEST=<dir> STICKY_HOME=<dir>` plays through the app with events sent only to its own
/// windows (the real mouse and keyboard are left alone) and photographs the result.
enum SelfTest {
    static func run(_ desk: Desk, _ dir: String) {
        var log = ""
        func say(_ s: String) { log += s + "\n"; try? log.write(toFile: dir + "/log.txt", atomically: true, encoding: .utf8) }
        func shot(_ name: String, _ w: Int) {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            p.arguments = ["-x", "-o", "-l", "\(w)", "\(dir)/\(name).png"]; try? p.run()
        }
        func type(_ w: NSWindow, _ s: String, code: UInt16 = 0, _ m: NSEvent.ModifierFlags = []) {
            w.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: m, timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code)!)
        }
        func click(_ w: NSWindow, _ p: NSPoint) {
            func e(_ t: NSEvent.EventType) -> NSEvent { NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
            NSApp.postEvent(e(.leftMouseUp), atStart: false); w.sendEvent(e(.leftMouseDown))
        }
        var t = 0.5
        func step(_ wait: Double, _ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f); t += wait }
        func note() -> NoteController? { desk.testNotes.last }
        // a mark's centre: text origin is 20 pt inside the paper, rows are 24 pt high
        func mark(_ row: Int) -> NSPoint { NSPoint(x: 44 + 20 + 6, y: 58 + 190 - 20 - 13 - CGFloat(row) * 24) }

        if ProcessInfo.processInfo.environment["STICKY_TEST_RETURN"] != nil {
            func names() -> [String] { desk.notes.map { $0.note.title }.sorted() }
            func item() -> String { desk.menuBar.menu().items.filter { $0.title.hasPrefix("Return") }.map { "\($0.title) enabled=\($0.isEnabled)" }.joined() }
            var spots: [UUID: NSPoint] = [:]
            step(0.5) {
                say("nothing thrown: \(item())")
                for i in 1...5 { desk.newNote(edit: false); let n = note()!; n.view.text.contents = "○test \(i)"; n.view.text.changed(); spots[n.note.id] = NSPoint(x: n.note.x, y: n.note.y) }
            }
            step(2.6) { desk.toss([desk.notes[0]]) }
            step(3.0) { say("after one: \(item())"); desk.toss(Array(desk.notes[0..<3])) }
            step(2.4) { say("after three: \(item()) left=\(names())"); desk.returnLastThrown() }
            step(2.2) { say("click 1: \(names()) next: \(item())"); desk.returnLastThrown() }
            step(0.1) {
                let same = desk.notes.allSatisfy { n in spots[n.note.id].map { abs($0.x - n.note.x) < 1 && abs($0.y - n.note.y) < 1 } ?? false }
                say("click 2: \(names()) next: \(item()) old places=\(same) busy=\(desk.notes.filter(\.busy).count)")
                say("end"); exit(0)
            }
            return
        }
        if ProcessInfo.processInfo.environment["STICKY_TEST_MENU"] != nil {
            // photographs the open menu of a note, then picks a colour for two notes
            var menu: NSMenu!
            func later(_ d: Double, _ f: @escaping () -> Void) { RunLoop.main.add(Timer(timeInterval: d, repeats: false) { _ in f() }, forMode: .common) }
            step(1.6) { for i in 0..<2 { desk.newNote(edit: false); let n = note()!; n.move(to: NSPoint(x: 500 + i * 230, y: 500)); n.setColor(i == 0 ? .green : .yellow) } }
            step(0.6) {
                menu = desk.notes[0].view.menu(for: NSEvent())
                later(0.9) { if let w = NSApp.windows.first(where: { $0.isVisible && $0.level == .popUpMenu }) {
                    let f = w.frame, p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")   // see-through, so with what lies behind it
                    p.arguments = ["-x", "-R", "\(f.minX),\(NSScreen.screens[0].frame.maxY - f.maxY),\(f.width),\(f.height)", dir + "/menu.png"]; try? p.run()
                } else { say("no menu window: \(NSApp.windows.map { "\($0.className) \($0.level.rawValue) \($0.isVisible)" })") } }
                later(0.4) { menu.items.compactMap { $0.view as? ColorDots }.first!.hover(1) }
                later(1.8) {
                    let v = menu.items.compactMap { $0.view as? ColorDots }.first!, p = v.convert(NSPoint(x: v.accessibilityChildren()!.compactMap { $0 as? NSAccessibilityElement }.last!.accessibilityFrameInParentSpace().midX, y: 12), to: nil)
                    for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { NSApp.postEvent(NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: v.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false) }
                    say("clicking at \(p) in \(v.window!.className) hits \(v.window!.contentView!.hitTest(p)?.className ?? "nothing")")
                }
                later(3) { menu.cancelTracking() }
                let open = CACurrentMediaTime(); menu.popUp(positioning: nil, at: NSPoint(x: 560, y: 600), in: nil); say("menu closed after \((CACurrentMediaTime() - open).rounded()) s, color=\(desk.notes[0].note.color)")
            }
            step(0.3) {
                let dots = menu.items.compactMap { $0.view as? ColorDots }.first!
                say("dots=\(dots.accessibilityChildren()!.compactMap { $0 as? NSAccessibilityElement }.map { "\($0.accessibilityLabel()!):\($0.accessibilityValue()!)" })")
                dots.choose(1); say("one: \(desk.notes.map(\.note.color))")
                desk.picker.set(desk.notes); let both = desk.notes[0].view.menu(for: NSEvent())!.items.compactMap { $0.view as? ColorDots }.first!
                both.choose(2); say("both: \(desk.notes.map(\.note.color))")
            }
            step(0) { say("end"); exit(0) }
            return
        }
        if ProcessInfo.processInfo.environment["STICKY_TEST_SMOOTH"] != nil {
            // two of five are crumpled: the group offers to smooth just those two
            func tabs() -> String { desk.notes.flatMap { $0.view.tabPlaces.map(\.name) }.joined(separator: " | ") }
            func press(_ start: String) { for n in desk.notes { if let t = n.view.tabPlaces.first(where: { $0.name.hasPrefix(start) }) { click(n.window, t.at); return } }; say("no tab \(start)") }
            func pick(_ k: Range<Int>) { desk.picker.set(Array(desk.notes[k])) }
            func reliefs() -> [Float] { desk.notes.map(\.note.relief) }
            func photo(_ name: String) { if let c = desk.picker.carrier { shot(name, c.window.windowNumber) } }
            step(0.6) { for i in 1...5 { desk.newNote(edit: false); let n = note()!; n.view.text.contents = "○test \(i)"; n.view.text.changed(); n.move(to: NSPoint(x: 300 + i * 200, y: 500 - i * 10)) } }
            step(2.6) { desk.toss(Array(desk.notes[0..<2])) }
            step(2.4) { desk.returnLastThrown() }
            step(0.8) { say("reliefs=\(reliefs())"); pick(0..<3); say("3 smooth: \(tabs())"); pick(3..<5); say("2 crumpled: \(tabs())"); pick(0..<5); say("all 5: \(tabs())") }
            step(0.1) { photo("1-tabs"); say("menu: \(desk.notes[0].view.menu(for: NSEvent())!.items.map(\.title).filter { $0.contains("Notes") || $0.contains("Smooth") })"); Sound.played = [] }
            step(0.6) {}
            step(0.4) { press("smooth"); press("toss nothing") ; say("clicked: \(tabs())") }
            step(0.9) { photo("2-smoothing") }
            step(0.3) { photo("3-smooth"); say("after: reliefs=\(reliefs()) \(tabs()) sounds=\(Sound.played) picked=\(desk.picker.picked.count)") }
            // same number picked, but other notes: the tab must act on the new ones
            step(0.6) { pick(2..<5); let was = desk.picker.picked, low = desk.picker.carrier!; desk.picker.set([low, desk.notes[0], desk.notes[1]]); say("3 picked: \(was.map(\.note.title)), then \(desk.picker.picked.map(\.note.title)) same carrier=\(low === desk.picker.carrier) \(tabs())") }
            step(3.2) { let w = Set(desk.picker.picked.map(\.note.title)); press("toss"); say("tossing \(w.sorted())") }
            step(2.6) { say("left=\(desk.notes.map(\.note.title).sorted())"); desk.returnLastThrown() }
            step(0) { say("returned=\(desk.notes.count) tabs left=\(tabs())"); say("end"); exit(0) }
            return
        }
        if ProcessInfo.processInfo.environment["STICKY_TEST_HAND"] != nil {
            // two notes above all windows for a real mouse, moved by whoever runs this; logs where the second one is
            step(0.8) { for i in 0..<2 { desk.newNote(edit: false); note()!.move(to: NSPoint(x: 500 + i * 400, y: 400 - i * 100)) }; desk.raised = true }
            for _ in 0..<130 { step(0.1) { let c = note()!, p = c.currentPaper; say("\(CACurrentMediaTime()) \(p.minX) \(p.minY) belongs \(c.note.x) \(c.note.y) picked \(desk.picker.picked.count)") } }
            step(0) { exit(0) }
            return
        }
        if ProcessInfo.processInfo.environment["STICKY_TEST_ALIGN"] != nil {
            // ⌘-dragging next to a neighbour, dragging freely, and tidying a mess
            let S = Align.step
            func at(_ i: Int) -> NSPoint { NSPoint(x: desk.notes[i].note.x, y: desk.notes[i].note.y) }
            func arrived() -> Bool { desk.notes.allSatisfy { abs($0.currentPaper.minX - $0.note.x) < 1 && abs($0.currentPaper.minY - $0.note.y) < 1 && !$0.view.isSliding } }
            func rel(_ list: [NoteController]) -> [NSPoint] { let a = list[0].note; return list.map { NSPoint(x: (($0.note.x - a.x) / S * 100).rounded() / 100, y: (($0.note.y - a.y) / S * 100).rounded() / 100) } }
            func tabs() -> String { desk.notes.flatMap { $0.view.tabPlaces.map(\.name) }.joined(separator: " | ") }
            func press(_ start: String) { for n in desk.notes { if let t = n.view.tabPlaces.first(where: { $0.name.hasPrefix(start) }) { click(n.window, t.at); return } }; say("no tab \(start)") }
            func picture(_ name: String) {
                let f = NSScreen.main!.frame, ctx = CGContext(data: nil, width: Int(f.width), height: Int(f.height), bitsPerComponent: 8, bytesPerRow: 0, space: PaperRenderer.space, bitmapInfo: PaperRenderer.bgra)!
                ctx.setFillColor(CGColor(srgbRed: 0.80, green: 0.86, blue: 0.83, alpha: 1)); ctx.fill(f)
                let order = (NSWindow.windowNumbers(options: .allSpaces) ?? []).reversed().map(\.intValue)
                for k in order { if let c = desk.notes.first(where: { $0.window.windowNumber == k }) { let w = c.window; ctx.draw(PaperRenderer.shared.image(c.view.scene(), points: w.frame.size, scale: 2), in: w.frame) } }
                Shots.save(ctx.makeImage()!, dir + "/" + name + ".png")
            }
            step(0.6) { for i in 0..<4 { desk.newNote(edit: false); let n = note()!; n.view.text.contents = "○listek \(i + 1)"; n.view.text.changed(); n.setColor(NoteColor.allCases[i * 2]) }
                for (i, p) in [(400, 500), (900, 200), (1100, 600), (1300, 90)].enumerated() { desk.notes[i].move(to: NSPoint(x: p.0, y: p.1)) } }
            step(0.7) { desk.notes[1].drag(to: NSPoint(x: 400 + S + 31, y: 500 - 22), snapping: false); say("free: \(at(1))") }
            step(0.05) { desk.notes[1].drag(to: NSPoint(x: 400 + S + 31, y: 500 - 22), snapping: true); say("⌘ belongs: \(rel(Array(desk.notes[0...1]))) paper still on its way=\(!arrived())") }
            step(0.9) { desk.notes[1].drag(to: NSPoint(x: 400 + S + 40, y: 500 - 30), snapping: true) }
            step(0.05) { say("⌘ and moving on: \(rel(Array(desk.notes[0...1]))) arrived=\(arrived())"); desk.notes[1].dragEnded() }
            step(0.7) { desk.notes[2].drag(to: NSPoint(x: 400 - 25, y: 500 - S + 35), snapping: true); desk.notes[2].dragEnded(); desk.notes[3].drag(to: NSPoint(x: 400 + S - 41, y: 500 - S - 38), snapping: true); desk.notes[3].dragEnded() }
            step(0.1) { say("square: \(rel(desk.notes)) arrived=\(arrived())"); picture("1-square")
                desk.notes[3].drag(to: NSPoint(x: 400 + 70, y: 500 + 80), snapping: true); say("⌘ on top of another note stays free: \(at(3))")
                desk.notes[3].drag(to: NSPoint(x: 400 + 5, y: 500 + 4), snapping: true); say("⌘ right on it: \(at(3))"); desk.notes[3].dragEnded() }
            step(0.6) { for (i, p) in [(420, 520), (690, 470), (380, 260), (640, 330)].enumerated() { desk.notes[i].move(to: NSPoint(x: p.0, y: p.1)) }; desk.picker.set(desk.notes); say("mess: \(tabs()) | menu \(desk.notes[0].view.menu(for: NSEvent())!.items.map(\.title).filter { $0.contains("Tidy") })") }
            step(0.12) { picture("2-mess"); if let c = desk.picker.carrier { shot("2-tabs", c.window.windowNumber) }; press("tidy") }
            step(1.2) { picture("3-sliding") }
            step(0.7) { picture("4-tidy"); say("tidy: \(rel(desk.notes)) at \(at(0)) arrived=\(arrived()) picked=\(desk.picker.picked.count) \(tabs())") }
            // three carried together next to a fourth
            step(0.1) { desk.picker.set([]); desk.notes[3].move(to: NSPoint(x: 900, y: 300)); let start = NSPoint(x: at(0).x + 90, y: at(0).y + 90), was = at(0); desk.picker.set(Array(desk.notes[0..<3]))
                let pile = desk.pickUp(desk.notes[0], at: start), to = NSPoint(x: start.x + 900 - 2 * S - was.x + 33, y: start.y + 300 - was.y - 28); pile.move(to: to); desk.letGo(pile, at: to, snapping: true) }
            step(1.5) {}
            step(0.1) { say("three beside the fourth: \(rel([desk.notes[3], desk.notes[0], desk.notes[1], desk.notes[2]])) arrived=\(arrived())") }
            step(0) {
                // many random messes: never overlapping, on the screen, and tidy the second time
                let v = NSScreen.main!.visibleFrame; var bad = 0, over = 0, off = 0, again = 0, on = 0, worst = 0.0
                func hit(_ a: NSRect, _ b: NSRect) -> Bool { a.insetBy(dx: 4, dy: 4).intersects(b.insetBy(dx: 4, dy: 4)) }
                func some(_ n: Int) -> [NSRect] { (0..<n).map { _ in NSRect(x: .random(in: v.minX...v.maxX - 190), y: .random(in: v.minY...v.maxY - 190), width: 190, height: 190) } }
                for k in 0..<400 {
                    let a = some(2 + k % 9), o = some(k % 4), t = CACurrentMediaTime()
                    let g = Align.grid(a, around: o, in: v).map { NSRect(origin: $0, size: a[0].size) }; worst = max(worst, CACurrentMediaTime() - t)
                    for i in g.indices { for j in 0..<i where hit(g[i], g[j]) { bad += 1 } }
                    if g.contains(where: { r in o.contains { hit(r, $0) } }) { over += 1 }
                    if g.contains(where: { !v.insetBy(dx: -1, dy: -1).contains($0) }) { off += 1 }
                    if zip(Align.grid(g, around: o, in: v), g).contains(where: { hypot($0.x - $1.minX, $0.y - $1.minY) > 1 }) { again += 1 }
                    let m = some(1), d = Align.snap(m, to: o, in: v), r = m[0].offsetBy(dx: d.x ?? 0, dy: d.y ?? 0)
                    if (d.x != nil || d.y != nil) && o.contains(where: { hit(r, $0) }) { on += 1 }
                }
                say("400 messes: overlapping=\(bad) on others=\(over) off screen=\(off) different second time=\(again) snapped onto a note=\(on) slowest=\((worst * 1000).rounded()) ms")
                say("end"); exit(0)
            }
            return
        }
        if ProcessInfo.processInfo.environment["STICKY_TEST_PILE"] != nil {
            // pick, carry, spread, throw and get back a group; the pointer is only pretended
            func bin() -> NSPoint { let s = NSScreen.main!; return Dock.trash(on: s).map { NSPoint(x: $0.midX, y: $0.midY) } ?? NSPoint(x: s.frame.midX, y: s.frame.minY + 2) }
            var pile: Pile?, homes: [NSPoint] = [], start = NSPoint.zero
            func picture(_ name: String) {   // our notes only, nothing else from the screen
                let f = NSScreen.main!.frame, ctx = CGContext(data: nil, width: Int(f.width), height: Int(f.height), bitsPerComponent: 8, bytesPerRow: 0, space: PaperRenderer.space, bitmapInfo: PaperRenderer.bgra)!
                ctx.setFillColor(CGColor(srgbRed: 0.80, green: 0.86, blue: 0.83, alpha: 1)); ctx.fill(f)
                let order = (NSWindow.windowNumbers(options: .allSpaces) ?? []).reversed().map(\.intValue)
                for k in order { if let c = desk.notes.first(where: { $0.window.windowNumber == k }) { let w = c.window; ctx.draw(PaperRenderer.shared.image(c.view.scene(), points: w.frame.size, scale: 2), in: w.frame) } }
                Shots.save(ctx.makeImage()!, dir + "/" + name + ".png")
            }
            func offsets() -> [NSPoint] { let a = desk.notes[0].note; return desk.notes.map { NSPoint(x: ($0.note.x - a.x).rounded(), y: ($0.note.y - a.y).rounded()) } }
            func atHome() -> Bool { desk.notes.allSatisfy { abs($0.currentPaper.minX - $0.note.x) < 1 && abs($0.currentPaper.minY - $0.note.y) < 1 && $0.view.scale == 1 && !$0.busy } }
            step(0.6) {
                for i in 0..<8 {
                    desk.newNote(edit: false); let n = note()!
                    n.view.text.contents = "○listek \(i + 1)\n●narejeno"; n.view.text.changed(); n.setColor(NoteColor.allCases[i % 8])
                    n.move(to: NSPoint(x: 700 + (i % 3) * 215 + i * 4, y: 640 - (i / 3) * 215 - (i % 2) * 14)); n.view.redraw()
                }
                homes = offsets()
            }
            step(0.7) { desk.picker.box(NSPoint(x: 660, y: 900), NSPoint(x: 1400, y: 150)); say("picked=\(desk.picker.picked.count) of \(desk.notes.count)") }
            step(0.1) { picture("1-picked"); start = NSPoint(x: desk.notes[4].note.x + 60, y: desk.notes[4].note.y + 80); pile = desk.pickUp(desk.notes[4], at: start) }
            step(0.10) {}
            step(0.7) { picture("2-gathering") }
            step(0.5) { pile!.move(to: NSPoint(x: start.x - 120, y: start.y + 20)) }
            step(0.10) { picture("3-pile"); desk.letGo(pile!, at: NSPoint(x: start.x - 120, y: start.y + 20)) }
            step(1.4) { picture("4-spreading") }
            step(0.1) { picture("5-back"); say("spread: same arrangement=\(offsets() == homes) settled=\(atHome()) levels=\(Set(desk.notes.map { $0.window.level.rawValue })) still picked=\(desk.picker.picked.count) tabs=\(desk.notes.flatMap { $0.view.tabPlaces.map(\.name) })"); for n in desk.notes where !(n.view.scale == 1 && !n.busy && abs(n.currentPaper.minX - n.note.x) < 1 && abs(n.currentPaper.minY - n.note.y) < 1) { say("  off: scale=\(n.view.scale) busy=\(n.busy) dx=\(n.currentPaper.minX - n.note.x) dy=\(n.currentPaper.minY - n.note.y)") } }
            step(0.4) { desk.picker.box(NSPoint(x: 400, y: 900), NSPoint(x: 1400, y: 100)); say("again picked=\(desk.picker.picked.count), tab on \(desk.picker.carrier != nil)") }
            step(0.6) { pile = desk.pickUp(desk.notes[0], at: NSPoint(x: desk.notes[0].note.x + 90, y: desk.notes[0].note.y + 90)); pile!.move(to: bin()) }
            step(3.4) { Flight.frameTimes = []; let a = CACurrentMediaTime(); desk.letGo(pile!, at: bin()); say("getting 8 ready took \(((CACurrentMediaTime() - a) * 1000).rounded()) ms") }
            step(0.7) {
                let d = zip(Flight.frameTimes.dropFirst(), Flight.frameTimes).map { ($0 - $1) * 1000 }.sorted()
                say("threw 8: frames=\(d.count) median=\(d[d.count / 2]) p95=\(d[d.count * 95 / 100]) worst=\(d.last!)")
                say("left=\(desk.notes.count) trashed=\(desk.allTrashed.count) still picked=\(desk.picker.picked.count)")
                for u in desk.allTrashed { try! FileManager.default.moveItem(at: u, to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["STICKY_HOME"]! + "/Desktop/" + u.lastPathComponent)) }
            }
            step(2.8) {}
            step(0.1) { picture("6-returned"); say("returned=\(desk.notes.count) all crumpled=\(desk.notes.allSatisfy { $0.note.relief == 1 }) settled=\(atHome())"); say("end"); exit(0) }
            return
        }
        if ProcessInfo.processInfo.environment["STICKY_TEST_NEW"] != nil {
            // every new note moves and sounds once, and leaves the others alone
            for (name, make) in [("shortcut", { desk.newNote() }), ("icon", { desk.menuBar.tearOff() })] {
                step(1.8) { make() }
                step(0.1) { Sound.played = []; make() }
                step(1.8) { let old = desk.testNotes[desk.testNotes.count - 2]; say("\(name): previous note moving=\(old.view.isMoving)") }
                step(0.1) { say("\(name): sounds=\(Sound.played)"); Sound.played = []; note()!.stopEditing() }
                step(0.1) { say("\(name): on finishing, moving=\(note()!.view.isMoving) sounds=\(Sound.played)") }
            }
            step(0) { say("end"); exit(0) }
            return
        }
        if ProcessInfo.processInfo.environment["STICKY_TEST_ICON"] != nil {
            step(0.6) { say("icon at 0.5 s: \(desk.menuBar.place)") }
            step(0.05) { say("icon at 1.1 s: \(desk.menuBar.place), screen \(NSScreen.main!.frame)"); desk.menuBar.tearOff(); say("flying: key=\(note()!.window.isKeyWindow) alpha=\(note()!.window.alphaValue)"); for c in "hitro" { type(note()!.window, String(c)) } }
            for i in 0..<5 { step(0.09) { if let g = NSApp.windows.first(where: { $0.level == .statusBar && $0.ignoresMouseEvents && $0.isVisible && $0.frame.width > 800 }) { shot("tear\(i)", g.windowNumber) } } }
            step(0.7) {}
            step(0.4) { say("landed: alpha=\(note()!.window.alphaValue) level=\(note()!.window.level.rawValue) text=\(note()!.note.text)"); shot("landed", note()!.window.windowNumber); type(note()!.window, "\u{1b}", code: 53) }
            step(0.4) { say("stuck: level=\(note()!.window.level.rawValue)"); desk.raised = true; say("shown: levels=\(desk.testNotes.map { $0.window.level.rawValue })") }
            step(0.2) { note()!.startEditing(); note()!.stopEditing(); say("edited while shown: raised=\(desk.raised) level=\(note()!.window.level.rawValue)"); desk.raised = false; say("put back: levels=\(desk.testNotes.map { $0.window.level.rawValue })") }
            step(0.3) {
                say("menu=\(desk.menuBar.menu().items.map(\.title)) note menu=\(note()!.view.menu(for: NSEvent())!.items.map(\.title))")
                let old = desk.menuBar.visible
                desk.menuBar.visible = false; desk.menuBar.tearOff(); say("hidden icon: still makes notes=\(desk.testNotes.count)"); desk.menuBar.visible = true; desk.menuBar.visible = old
            }
            step(0.5) {}
            step(0) { say("end"); exit(0) }
            return
        }
        if ProcessInfo.processInfo.environment["STICKY_TEST_BIN"] != nil {
            // short run: frame pacing, the visible bin, and a file dragged out onto the desktop
            let shots = ProcessInfo.processInfo.environment["STICKY_TEST_SHOTS"] != nil
            step(0.7) { desk.newNote() }
            step(0.3) { for c in "Kava/čaj" { type(note()!.window, String(c)) }; shot("caret", note()!.window.windowNumber) }
            step(1.65) { Flight.frameTimes = []; note()!.toss() }
            if shots { for i in 0..<9 { step(0.05) { if let g = NSApp.windows.first(where: { $0.level == .statusBar && $0.isVisible }) { shot("bin\(i)", g.windowNumber) } } } }
            step(1.2) {}
            step(0.8) {
                let d = zip(Flight.frameTimes.dropFirst(), Flight.frameTimes).map { ($0 - $1) * 1000 }.sorted()
                say("frames=\(d.count) median=\(d[d.count / 2]) p95=\(d[d.count * 95 / 100]) worst=\(d.last!)")
                say("notes=\(desk.testNotes.count) trashed=\(desk.lastTrashed?.lastPathComponent ?? "-")")
                let to = URL(fileURLWithPath: ProcessInfo.processInfo.environment["STICKY_HOME"]! + "/Desktop/" + desk.lastTrashed!.lastPathComponent)
                try! FileManager.default.moveItem(at: desk.lastTrashed!, to: to)
            }
            step(2.0) {}
            step(0) {
                let left = try! FileManager.default.contentsOfDirectory(atPath: ProcessInfo.processInfo.environment["STICKY_HOME"]! + "/Desktop")
                say("from desktop: notes=\(desk.testNotes.count) text=\(note()!.note.text) relief=\(note()!.note.relief) mouse=\(NSEvent.mouseLocation) at=\(note()!.paperFrame) left=\(left)")
                exit(0)
            }
            return
        }
        step(0.8) { desk.newNote() }
        step(0.6) {
            guard let w = note()?.window else { return }
            say("editing key=\(w.isKeyWindow) level=\(w.level.rawValue)")
            for c in "kupi mleko" { type(w, String(c)) }; type(w, "\r", code: 36)
            for c in "pokliči mamo" { type(w, String(c)) }; type(w, "\r", code: 36)
            for c in "zalij" { type(w, String(c)) }
            say("text=\(note()!.note.text.debugDescription)")
        }
        step(0.4) { shot("1-typing", note()!.window.windowNumber) }
        step(0.4) { type(note()!.window, "\u{1b}", code: 53) }
        step(0.6) { Sound.played = []; say("after esc: editing=\(note()!.editing) level=\(note()!.window.level.rawValue) key=\(note()!.window.isKeyWindow)"); click(note()!.window, mark(0)) }
        step(0) {}
        step(0.06) { click(note()!.window, mark(1)) }
        step(0.15) { say("second tick being drawn: sounds=\(Sound.played.count)") }
        step(1.2) { shot("2-crossing", note()!.window.windowNumber) }
        step(1.2) { say("two ticked: sounds=\(Sound.played) done=\(note()!.note.isDone) \(note()!.note.text.debugDescription)"); click(note()!.window, mark(2)) }
        step(0.5) { say("all ticked: done=\(note()!.note.isDone)"); shot("3-done", note()!.window.windowNumber) }
        step(0.1) { say("tabs click"); click(note()!.window, NSPoint(x: 44 + 40, y: 58 - 12)) }
        for i in 0..<16 { step(0.13) { if let g = NSApp.windows.first(where: { $0.level == .statusBar && $0.isVisible }) { shot(String(format: "4-flight%02d", i), g.windowNumber) } } }
        step(0.5) { say("after toss: notes=\(desk.testNotes.count) thrown=\((try? FileManager.default.contentsOfDirectory(atPath: Store.shared.thrown.path)) ?? [])") }
        step(0.1) { say("trashed at \(desk.lastTrashed?.path ?? "nowhere")") }
        // Finder's Put Back moves the file to where it came from
        step(0.3) { if let u = desk.lastTrashed { do { try FileManager.default.moveItem(at: u, to: Store.shared.thrown.appendingPathComponent(u.lastPathComponent)); say("put back") } catch { say("put back failed \(error)") } } }
        for i in 0..<9 { step(0.18) { if let g = NSApp.windows.first(where: { $0.level == .statusBar && $0.isVisible }) { shot(String(format: "5-back%02d", i), g.windowNumber) } } }
        step(0.6) { say("restored: notes=\(desk.testNotes.count) relief=\(note()!.note.relief)"); shot("6-crumpled", note()!.window.windowNumber) }
        step(0.5) { click(note()!.window, NSPoint(x: 44 + 30, y: 58 - 12)) }
        step(1.2) { shot("7-smoothing", note()!.window.windowNumber) }
        step(0.5) { say("smoothed relief=\(note()!.note.relief)"); shot("8-smooth", note()!.window.windowNumber) }
        step(0.4) {}
        step(0) { say("end"); exit(0) }
    }
}
