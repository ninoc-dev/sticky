import AppKit
import simd

/// A click-through sheet of glass over one screen on which paper flies. It exists only during an animation.
final class Flight: NSObject {
    private let window: NSWindow
    private let layer: CAMetalLayer
    private let screen: NSScreen
    private var link: CADisplayLink?
    private var start: CFTimeInterval = 0
    private let duration: Double
    private let frame: (Double) -> [PaperScene]
    private var cues: [(Double, () -> Void)]
    private let done: () -> Void
    static var frameTimes: [CFTimeInterval] = []   // read by SelfTest
    private var alive: Flight?      // keeps itself until finished

    private init(screen: NSScreen, duration: Double, cues: [(Double, () -> Void)], frame: @escaping (Double) -> [PaperScene], done: @escaping () -> Void) {
        self.screen = screen; self.duration = duration; self.frame = frame; self.cues = cues; self.done = done
        window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        layer = PaperRenderer.layer(scale: screen.backingScaleFactor)
        super.init()
        window.isOpaque = false; window.backgroundColor = .clear; window.hasShadow = false; window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false; window.level = .statusBar; window.animationBehavior = .none
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        let v = NSView(frame: NSRect(origin: .zero, size: screen.frame.size)); v.wantsLayer = true
        layer.frame = v.bounds; layer.drawableSize = CGSize(width: v.bounds.width * layer.contentsScale, height: v.bounds.height * layer.contentsScale)
        v.layer!.addSublayer(layer); window.contentView = v
    }

    private func run() {
        alive = self
        PaperRenderer.shared.draw(frame(0), on: layer, points: screen.frame.size, wait: true)
        window.orderFrontRegardless()
        link = window.contentView!.displayLink(target: self, selector: #selector(tick(_:)))
        link!.add(to: .main, forMode: .common)
    }

    @objc private func tick(_ l: CADisplayLink) {
        if start == 0 { start = l.timestamp }
        let t = min(duration, l.targetTimestamp - start)
        Self.frameTimes.append(l.timestamp)
        while let c = cues.first, c.0 <= t { cues.removeFirst(); c.1() }
        PaperRenderer.shared.draw(frame(t), on: layer, points: screen.frame.size)
        guard t >= duration else { return }
        l.invalidate(); link = nil
        cues.forEach { $0.1() }; done()
        // let the real note appear underneath before the glass goes away
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { self.window.orderOut(nil); self.window.contentView = nil; self.alive = nil }
    }

    fileprivate static func ease(_ t: Float) -> Float { t * t * (3 - 2 * t) }

    /// One sheet on its way: how it looks, where it lies, and what to do when it leaves and arrives.
    struct Sheet {
        var scene: PaperScene
        var paper: NSRect
        var started: () -> Void = {}
        var landed: () -> Void = {}
    }

    /// Crumples notes where they are and throws them into the Trash one after another, or off the
    /// screen when the Dock is hidden.
    static func toss(_ sheets: [Sheet], screen: NSScreen) {
        let bin = Dock.trash(on: screen), gap = min(0.13, 0.9 / Double(sheets.count))
        let throwsOf = sheets.enumerated().map { Throw($1.scene, paper: $1.paper, screen: screen, bin: bin, begin: Double($0) * gap) }
        var cues: [(Double, () -> Void)] = []
        for (s, t) in zip(sheets, throwsOf) {
            if t.begin > 0 { cues.append((t.begin, { s.started(); Sound.crumple.play(quiet: true) })) }
            cues.append((t.end - 0.03, { s.landed(); if bin != nil { Sound.bin.play() } }))
        }
        cues.sort { $0.0 < $1.0 }
        Sound.crumple.play()
        Flight(screen: screen, duration: throwsOf.map(\.end).max()! + 0.02, cues: cues, frame: { t in
            throwsOf.compactMap { $0.scene(at: t) }
        }, done: {}).run()
        sheets.first?.started()
    }

    private struct Throw {
        let scene: PaperScene, begin: Double, from, to: SIMD2<Float>, rim: Float?
        let apex, tUp, endScale: Float, air: Double, axis: SIMD3<Float>
        let squeeze = 0.95, hold = 0.16, g: Float = 3600
        var end: Double { begin + squeeze + hold + air }

        init(_ scene: PaperScene, paper: NSRect, screen: NSScreen, bin: NSRect?, begin: Double) {
            self.scene = scene; self.begin = begin
            let f = screen.frame, H = Float(f.height), W = Float(f.width)
            from = SIMD2(Float(paper.midX - f.minX), Float(f.maxY - paper.midY))
            rim = bin.map { Float(f.maxY - $0.maxY) + Float($0.height) * 0.20 }
            to = bin.map { SIMD2(Float($0.midX - f.minX), Float(f.maxY - $0.midY)) }
                ?? SIMD2(min(max(from.x + (from.x > W / 2 ? -1 : 1) * W * 0.22, 80), W - 80), H + 110)
            // a real parabola: up a little, then gravity
            apex = min(from.y, to.y) - (bin == nil ? 70 : 110)
            tUp = sqrt(2 * max(from.y - apex, 1) / g)
            air = Double(tUp + sqrt(2 * max(to.y - apex, 1) / g))
            endScale = bin.map { Float($0.width) * 0.62 / (0.37 * scene.side) } ?? 0.92
            axis = simd_normalize(SIMD3<Float>(0.5, 0.3, from.x > to.x ? -0.9 : 0.9))
        }

        func scene(at time: Double) -> PaperScene? {
            let t = time - begin
            guard t >= 0, time < end else { return nil }
            var s = scene; s.center = from
            let back0 = SIMD2<Float>((from.x > to.x ? 1 : -1) * 9, 10)
            if t < squeeze + hold {
                let k = Float(min(1, t / squeeze))
                // hands squeeze in a few pushes, not evenly
                s.pose.crumple = min(1, k + 0.035 * sin(k * 19) * (1 - k))
                s.height = max(scene.height * (1 - k), 22 * ease(k))
                let w = sin(Float(t) * 21) * 0.05 * ease(k) * (t < squeeze ? 1 : 0)
                let back = Float(max(0, t - squeeze) / hold)
                s.rotation = simd_quatf(angle: w - 0.35 * ease(back), axis: axis) * scene.rotation
                s.center += back0 * ease(back)
                return s
            }
            let a = Float(t - squeeze - hold), k = min(1, a / Float(air)), start = from + back0
            s.pose.crumple = 1
            let y = apex + 0.5 * g * (a - tUp) * (a - tUp)
            s.center = SIMD2(start.x + (to.x - start.x) * k, y + 10 * (1 - k))
            s.side = scene.side * (1 + 0.16 * sin(min(1, k * 1.6) * .pi) + (endScale - 1) * smooth(0.25, 1, k))
            s.height = 22 + 170 * sin(k * .pi * 0.9)
            s.shadow = 1 - smooth(0.75, 1, k)
            s.rotation = simd_quatf(angle: -0.35 + a * 11, axis: axis) * scene.rotation
            if let rim, s.center.y > rim - s.side * 0.45, k > 0.6 { s.clipY = rim }   // drops behind the rim of the bin
            return s
        }
    }

    /// A fresh sheet comes off the pad in the menu bar and settles on the desk.
    static func tear(_ scene: PaperScene, paper: NSRect, from pad: NSPoint, screen: NSScreen, done: @escaping () -> Void) {
        let f = screen.frame
        let to = SIMD2<Float>(Float(paper.midX - f.minX), Float(f.maxY - paper.midY))
        let from = SIMD2<Float>(Float(pad.x - f.minX), Float(f.maxY - pad.y))
        let side: Float = to.x < from.x ? 1 : -1
        Flight(screen: screen, duration: 0.55, cues: [], frame: { t in
            var s = scene
            let k = Float(min(1, t / 0.55)), e = 1 - pow(1 - k, 3)
            s.center = SIMD2(from.x + (to.x - from.x) * e, from.y + (to.y - from.y) * ease(k))
            s.side = 14 + (scene.side - 14) * e
            s.pose.lift = 1.1 * sin(k * .pi) + 0.25 * k; s.pose.curl = 1 + 0.6 * (1 - k)
            s.height = 60 * sin(k * .pi) * (1 - k * 0.6) + 14 * k; s.shadow = smooth(0, 0.3, k)
            s.rotation = simd_quatf(angle: side * 0.30 * sin(k * .pi) * (1 - k * 0.5), axis: SIMD3(0, 0, 1))
            return [s]
        }, done: done).run()
    }

    /// Balls from the Trash open up again on the desk.
    static func unfold(_ sheets: [Sheet], from drop: @escaping (NSRect) -> NSPoint, screen: NSScreen) {
        let f = screen.frame, fall = 0.30, open = 1.15, gap = 0.11, one = fall + 0.1 + open
        let axis = simd_normalize(SIMD3<Float>(0.4, 0.8, 0.5))
        func point(_ p: NSPoint) -> SIMD2<Float> { SIMD2(Float(p.x - f.minX), Float(f.maxY - p.y)) }
        let ways = sheets.map { (point(drop($0.paper)), point(NSPoint(x: $0.paper.midX, y: $0.paper.midY))) }
        var cues: [(Double, () -> Void)] = []
        for (i, s) in sheets.enumerated() {
            cues.append((Double(i) * gap + fall + 0.06, { Sound.uncrumple.play(quiet: i > 0) }))
            cues.append((Double(i) * gap + one, s.landed))
        }
        cues.sort { $0.0 < $1.0 }
        Flight(screen: screen, duration: Double(sheets.count - 1) * gap + one, cues: cues, frame: { time in
            sheets.enumerated().compactMap { i, sheet in
                let t = time - Double(i) * gap, (from, to) = ways[i]
                guard t >= 0 else { return nil }
                var s = sheet.scene
                let a = Float(min(1, t / fall)), k = Float(max(0, min(1, (t - fall - 0.1) / open)))
                let e = 1 - pow(1 - k, 2.2)
                s.pose.crumple = 1 - e
                let way = ease(max(a * 0.5, min(1, a * 0.5 + k)))
                s.center = from + (to - from) * way
                s.center.y -= min(120, simd_length(to - from) * 0.18) * sin(way * .pi)
                s.side = sheet.scene.side * (0.55 + 0.45 * ease(a))
                s.height = 70 * (1 - a * a) + 14 * (1 - e) * a
                s.shadow = a
                s.rotation = simd_quatf(angle: 1.4 * (1 - ease(min(1, a * 0.6 + e))), axis: axis)
                return s
            }
        }, done: {}).run()
    }
}
