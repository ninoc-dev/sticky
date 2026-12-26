import AppKit
import Carbon.HIToolbox
import ServiceManagement

/// All notes on the desktop, and their way to the Trash and back.
final class Desk: NSObject, NSApplicationDelegate {
    private(set) var notes: [NoteController] = []
    private(set) lazy var picker = Picker(desk: self)
    var testNotes: [NoteController] { notes }
    private(set) var lastTrashed: URL?
    private(set) var allTrashed: [URL] = []     // read by SelfTest
    private var watcher: FolderWatcher?
    private var hotKeys: [EventHotKeyRef?] = []
    private let thrown = Thrown()
    private(set) var menuBar: MenuBar!
    private let files = DispatchQueue(label: "sticky.files")
    private let desktop = ProcessInfo.processInfo.environment["STICKY_HOME"].map { URL(fileURLWithPath: $0 + "/Desktop").resolvingSymlinksInPath() }
        ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    private var mayWatchDesktop: Bool {
        get { UserDefaults.standard.bool(forKey: "watchDesktop") || ProcessInfo.processInfo.environment["STICKY_HOME"] != nil }
        set { UserDefaults.standard.set(newValue, forKey: "watchDesktop") }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        registerHotKey(); _ = picker; menuBar = MenuBar(desk: self)
        let saved = Store.shared.load()
        for var note in saved { keepOnScreen(&note); let c = NoteController(note, desk: self); notes.append(c); c.show() }
        watch(); recover(launching: true)
        if notes.isEmpty && !UserDefaults.standard.bool(forKey: "welcomed") { newNote(edit: false) }
        UserDefaults.standard.set(true, forKey: "welcomed")
        if let dir = ProcessInfo.processInfo.environment["STICKY_TEST"] { SelfTest.run(self, dir) }
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }
    func applicationWillTerminate(_ n: Notification) { save() }
    /// Opening the app again is the way back when no note is left to right-click.
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { if notes.isEmpty { newNote() }; return false }
    func application(_ app: NSApplication, open urls: [URL]) { recover(urls.filter { $0.pathExtension == Trash.ext }, at: NSEvent.mouseLocation) }

    @discardableResult private func save() -> Bool { Store.shared.save(notes.map(\.note)) }
    func changed() { Store.shared.saveSoon { [weak self] in self?.notes.map(\.note) ?? [] } }

    // MARK: new notes

    /// `from` is where the sheet is torn off, for a note taken from the menu bar.
    func newNote(edit: Bool = true, from pad: NSPoint? = nil) {
        picker.set([])
        var note = Note()
        note.color = UserDefaults.standard.string(forKey: "color").flatMap(NoteColor.init) ?? .yellow
        let mouse = NSEvent.mouseLocation, screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main!
        let p = freeSpot(on: screen); note.x = p.x; note.y = p.y
        let c = NoteController(note, desk: self); notes.append(c)
        if let pad {
            // the real note is already there, unseen, so typing works while the sheet is still flying
            let sheet = c.view.freshInk(); c.window.alphaValue = 0; c.show()
            var s = c.view.scene(); s.ink = sheet
            Flight.tear(s, paper: c.paperFrame, from: pad, screen: c.screen) { c.window.alphaValue = 1; c.view.press() }
        } else { c.show(); c.view.press() }
        if edit { c.startEditing(held: true) }
        save()
    }

    /// Top right corner first, then down the edge, then the next column.
    private func freeSpot(on s: NSScreen) -> NSPoint {
        let v = s.visibleFrame, step = Align.step
        var x = v.maxX - Note.side - Note.edge
        while x > v.minX {
            var y = v.maxY - Note.side - Note.edge
            while y > v.minY {
                let r = NSRect(x: x, y: y, width: Note.side, height: Note.side)
                if !notes.contains(where: { $0.paperFrame.insetBy(dx: 6, dy: 6).intersects(r) }) { return r.origin }
                y -= step
            }
            x -= step
        }
        return NSPoint(x: v.midX - Note.side / 2 + .random(in: -80...80), y: v.midY - Note.side / 2 + .random(in: -80...80))
    }

    private func keepOnScreen(_ n: inout Note) {
        let r = NSRect(x: n.x, y: n.y, width: Note.side, height: Note.side)
        if NSScreen.screens.contains(where: { let i = $0.frame.intersection(r); return i.width > 50 && i.height > 50 }) { return }
        guard let v = NSScreen.main?.visibleFrame else { return }
        n.x = min(max(n.x, v.minX + 10), v.maxX - Note.side - 10); n.y = min(max(n.y, v.minY + 10), v.maxY - Note.side - 10)
    }
    @objc private func screensChanged() { for c in notes { var n = c.note; keepOnScreen(&n); c.move(to: NSPoint(x: n.x, y: n.y)) } }

    // MARK: straight next to each other

    private func hanging(on s: NSScreen, but those: [NoteController]) -> [NSRect] {
        notes.filter { c in !c.busy && !those.contains { $0 === c } && s.frame.intersects(c.paperFrame) }.map(\.paperFrame)
    }
    /// The straight place near `p` for a note in the hand, as far as there is one.
    func snap(_ c: NoteController, at p: NSPoint) -> (x: CGFloat?, y: CGFloat?) {
        let r = NSRect(origin: p, size: c.paperFrame.size), s = screen(at: NSPoint(x: r.midX, y: r.midY))
        let d = Align.snap([r], to: hanging(on: s, but: [c]), in: s.visibleFrame)
        return (d.x.map { p.x + $0 }, d.y.map { p.y + $0 })
    }

    /// Where the picked notes would go; only those that are not there yet.
    private var tidying: [(note: NoteController, to: NSPoint)] {
        let picked = picker.picked.filter { !$0.busy }
        return Dictionary(grouping: picked, by: \.screen).flatMap { s, group in
            zip(group, Align.grid(group.map(\.paperFrame), around: hanging(on: s, but: group), in: s.visibleFrame)).map { ($0, $1) }
        }.filter { hypot($0.note.note.x - $0.to.x, $0.note.note.y - $0.to.y) > 1 }
    }
    var canTidy: Bool { !tidying.isEmpty }
    /// Slides the picked notes into even rows, one shortly after the other from the top left.
    func tidyPicked() {
        let all = tidying.sorted { $0.to.x - $0.to.y < $1.to.x - $1.to.y }
        guard !all.isEmpty else { return }
        for (i, a) in all.enumerated() { a.note.glide(to: a.to, after: Float(i) * 0.035) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.26 + Double(all.count) * 0.035) { Sound.stick.play() }
        picker.picked.forEach { $0.view.updateTabs() }
        changed()
    }

    // MARK: into the Trash

    /// Smooths the picked notes that are crumpled, one shortly after the other from left to right.
    func smoothPicked() {
        let all = picker.picked.filter { $0.needsSmoothing && !$0.busy }.sorted { $0.note.x < $1.note.x }
        for (i, c) in all.enumerated() { c.smoothOut(after: Float(i) * 0.07) }
        picker.carrier?.view.updateTabs()
    }

    func toss(_ list: [NoteController]) {
        picker.set([])
        let throwID = UUID()
        for (screen, group) in Dictionary(grouping: list, by: \.screen) {
            Flight.toss(group.compactMap { c in
                let paper = c.currentPaper
                guard let scene = c.letGo(), let ink = scene.ink else { return nil }
                let note = c.note, icon = Trash.icon(note, ink: ink)
                var url: URL?
                files.async { url = Trash.prepare(note, icon: icon) }
                return Flight.Sheet(scene: scene, paper: paper, started: { c.window.orderOut(nil) }, landed: { [weak self] in
                    self?.files.async {
                        var ok = false, out: NSURL?
                        if let url { ok = (try? FileManager.default.trashItem(at: url, resultingItemURL: &out)) != nil }
                        DispatchQueue.main.async { self?.landed(c, ok: ok, file: url, trashed: out as URL?, throwID: throwID) }
                    }
                })
            }, screen: screen)
        }
    }

    private func landed(_ c: NoteController, ok: Bool, file: URL?, trashed: URL?, throwID: UUID) {
        lastTrashed = trashed
        if ok {
            if let trashed { allTrashed.append(trashed); thrown.add(.init(id: c.note.id, file: trashed), throwID: throwID) }
            notes.removeAll { $0 === c }; save(); afterFirstToss(on: c.screen) }
        else { // nothing is lost if macOS refuses: the note comes back
            if let file { try? FileManager.default.removeItem(at: file) }
            c.comeBack(); NSSound.beep()
        }
    }

    // MARK: carrying several

    func pickUp(_ c: NoteController, at p: NSPoint) -> Pile {
        // the nearest notes end up highest in the pile
        func far(_ n: NoteController) -> Double { hypot(n.note.x - c.note.x, n.note.y - c.note.y) }
        let all = [c] + picker.picked.filter { $0 !== c }.sorted { far($0) < far($1) }
        all.forEach { $0.stopEditing() }
        return Pile(all, mouse: p) { [weak self] in
            Sound.stick.play(); self?.changed()
            all.forEach { $0.view.updateTabs() }
        }
    }

    func letGo(_ pile: Pile, at p: NSPoint, snapping: Bool = false) {
        // like files, the notes stay picked where they are put down
        if isBin(p) { picker.set([]); toss(pile.drop()) } else {
            let s = screen(at: p)
            pile.spread(on: s) { [self] frames in snapping ? Align.snap(frames, to: hanging(on: s, but: pile.notes), in: s.visibleFrame) : (nil, nil) }
            changed()
        }
    }

    private func screen(at p: NSPoint) -> NSScreen { NSScreen.screens.first { $0.frame.contains(p) } ?? NSScreen.main! }

    /// On the Trash; with a hidden Dock, the lower edge of the screen does the same.
    func isBin(_ p: NSPoint) -> Bool {
        let s = screen(at: p)
        if let t = Dock.trash(on: s) { return t.insetBy(dx: -12, dy: -14).contains(p) }
        return p.y <= s.frame.minY + 4
    }

    /// Permissions are asked for only once there is something to use them for.
    private func afterFirstToss(on screen: NSScreen) {
        guard ProcessInfo.processInfo.environment["STICKY_TEST"] == nil else { return }
        let first = !mayWatchDesktop
        mayWatchDesktop = true      // remembered at once, so quitting right after a throw cannot lose it
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [self] in
            if first { watch(); recover() }
            else if !Dock.isHiddenByUser, !AXIsProcessTrusted(), !UserDefaults.standard.bool(forKey: "askedDock") {
                UserDefaults.standard.set(true, forKey: "askedDock"); Dock.askForAccess()
            }
        }
    }

    // MARK: and back

    var lastThrownCount: Int { thrown.lastCount }

    /// Everything that was thrown away together comes back to where it hung. Again for the throw before it.
    func returnLastThrown() {
        let files = thrown.takeLast(to: Store.shared.thrown)
        guard !files.isEmpty else { NSSound.beep(); return }
        recover(files, at: nil, outOfBin: true)
    }

    private func watch() {
        watcher = FolderWatcher([Store.shared.thrown] + (mayWatchDesktop ? [desktop] : [])) { [weak self] in self?.recover() }
    }

    private func found(in folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == Trash.ext }
    }

    private func recover(launching: Bool = false) {
        if mayWatchDesktop { recover(found(in: desktop), at: launching ? nil : NSEvent.mouseLocation) }
        var back: [URL] = []
        for u in found(in: Store.shared.thrown) {
            if let n = Trash.read(u), let c = notes.first(where: { $0.note.id == n.id }) {
                // our own file on its way out, or a leftover from quitting in mid-air
                if !c.busy { try? FileManager.default.removeItem(at: u) }
            } else { back.append(u) }
        }
        recover(back, at: nil)
    }

    /// Several notes at once keep the arrangement they had.
    private func recover(_ urls: [URL], at point: NSPoint?, outOfBin: Bool = false) {
        let files = urls.compactMap { u in Trash.read(u).map { (u, $0) } }
        guard !files.isEmpty else { return }
        var shift = NSPoint.zero
        if let p = point {
            let x = files.map(\.1.x), y = files.map(\.1.y), h = Note.side / 2
            shift = NSPoint(x: p.x - h - (x.min()! + x.max()!) / 2, y: p.y - h - (y.min()! + y.max()!) / 2)
        }
        var fresh: [NoteController] = []
        for (url, saved) in files {
            var note = saved
            if notes.contains(where: { $0.note.id == note.id }) { note.id = UUID() }
            note.relief = 1; note.x += shift.x; note.y += shift.y
            keepOnScreen(&note)
            if let s = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: note.x + Note.side / 2, y: note.y + Note.side / 2)) })?.visibleFrame {
                note.x = min(max(note.x, s.minX + 6), s.maxX - Note.side - 6); note.y = min(max(note.y, s.minY + 6), s.maxY - Note.side - 6)
            }
            let c = NoteController(note, desk: self); notes.append(c)
            // the note is stored first, only then does its file go
            guard save(), (try? FileManager.default.removeItem(at: url)) != nil else { notes.removeAll { $0 === c }; save(); continue }
            c.busy = true; _ = c.view.freshInk(); fresh.append(c)
        }
        for (screen, group) in Dictionary(grouping: fresh, by: \.screen) {
            let bin = Dock.trash(on: screen).map { NSPoint(x: $0.midX, y: $0.midY) }
            Flight.unfold(group.map { c in Flight.Sheet(scene: c.view.scene(), paper: c.paperFrame, landed: { c.busy = false; c.show(); c.view.updateTabs() }) },
                          from: {
                if outOfBin { return bin ?? NSPoint(x: ($0.midX + screen.frame.midX) / 2, y: screen.frame.minY - 90) }
                return point ?? NSPoint(x: $0.midX, y: $0.midY + 150)
            }, screen: screen)
        }
    }

    // MARK: all notes at once

    var hasNotes: Bool { !notes.isEmpty }
    /// Brings every note above the windows until the next click somewhere else.
    var raised = false {
        didSet {
            guard raised != oldValue else { return }
            for c in notes where !c.busy { c.updateLevel(); if raised { c.window.orderFrontRegardless(); c.view.lookUp() } }
            picker.watch()      // a click somewhere else puts them back
        }
    }

    /// The same few settings in the menu bar and on every note.
    func addSettings(to m: NSMenu) {
        func add(_ title: String, on: Bool = false, _ f: @escaping () -> Void) { let i = ActionItem(title, "", f); i.state = on ? .on : .off; m.addItem(i) }
        add("Sounds", on: Sound.on) { Sound.on.toggle() }
        add("Open at Login", on: opensAtLogin) { self.opensAtLogin.toggle() }
        add("Icon in Menu Bar", on: menuBar.visible) { self.menuBar.visible.toggle() }
        m.addItem(.separator())
        add("Quit Sticky") { NSApp.terminate(nil) }
    }

    // MARK: system

    /// ⌃⌥N for a new note and ⌃⌥Z for the last throw, anywhere.
    private func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, me in
            var key = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key)
            let desk = Unmanaged<Desk>.fromOpaque(me!).takeUnretainedValue()
            if key.id == 2 { desk.returnLastThrown() } else { desk.newNote() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        for (id, code) in [(1, kVK_ANSI_N), (2, kVK_ANSI_Z)] {
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(UInt32(code), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x53544B59, id: UInt32(id)), GetApplicationEventTarget(), 0, &ref)
            hotKeys.append(ref)
            if status != noErr { NSLog("Sticky: shortcut \(id) is taken by another app (\(status))") }
        }
    }

    var opensAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set { do { if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { NSSound.beep() } }
    }
}
