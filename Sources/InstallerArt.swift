import AppKit
import simd

/// `Sticky --dmg-art <dir>` paints the background of the installer window with the app's own paper.
enum InstallerArt {
    static let size = CGSize(width: 680, height: 500)

    static func run(_ dir: String) {
        for (scale, name) in [(CGFloat(1), "background.png"), (2, "background@2x.png")] { Shots.save(paint(scale), dir + "/" + name) }
    }

    private static func paint(_ k: CGFloat) -> CGImage {
        let w = Int(size.width * k), h = Int(size.height * k)
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: PaperRenderer.space, bitmapInfo: PaperRenderer.bgra)!
        ctx.scaleBy(x: k, y: k)
        // a calm desk; mid-tone, so Finder's labels are readable in light and dark mode
        let g = CGGradient(colorsSpace: PaperRenderer.space, colors: [CGColor(srgbRed: 0.47, green: 0.66, blue: 0.64, alpha: 1), CGColor(srgbRed: 0.36, green: 0.55, blue: 0.55, alpha: 1)] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(g, startCenter: CGPoint(x: 260, y: 360), startRadius: 0, endCenter: CGPoint(x: 340, y: 250), endRadius: 470, options: .drawsAfterEndLocation)

        let text = NoteTextView.make()
        func put(_ words: String, _ color: NoteColor, x: Float, y: Float, side: Float, _ f: (inout PaperScene) -> Void) {
            var s = PaperScene()
            text.contents = words; s.ink = PaperRenderer.shared.upload(text.render(editing: false))
            s.color = color.paper; s.side = side; s.center = SIMD2(x, y); f(&s)
            ctx.draw(PaperRenderer.shared.image(s, points: size, scale: k), in: CGRect(origin: .zero, size: size))
        }
        // all the lists that are done, kicked down to the edge of the desk, back row first
        let balls: [(NoteColor, Float, Float, Float, Int, Float, Float)] = [   // colour, x, y, side, variant, turn, crumple
            (.green, 318, 446, 138, 1, 2.6, 1), (.orange, 424, 440, 146, 2, 0.5, 0.96), (.yellow, 522, 432, 140, 0, 4.0, 1), (.pink, 630, 430, 158, 1, 0.4, 1),
            (.pink, 268, 482, 150, 0, 1.2, 0.98), (.blue, 372, 474, 160, 2, 1.9, 0.97), (.yellow, 474, 479, 156, 1, 5.2, 0.95), (.green, 574, 472, 162, 0, 3.1, 1), (.blue, 662, 486, 164, 2, 4.4, 1),
            (.orange, 38, 482, 150, 1, 3.7, 1)]
        for (c, x, y, side, v, a, squeeze) in balls {
            put("○milk\n○call mum\n●pay rent\n○be paper", c, x: x, y: y, side: side) {
                $0.pose.variant = v; $0.pose.crumple = squeeze; $0.height = 6
                $0.rotation = simd_quatf(angle: a, axis: simd_normalize(SIMD3(0.25 * sin(a * 3), 0.25 * cos(a * 5), 1)))
            }
        }
        put("●download Sticky\n○drag it over there\n○never forget the milk again", .yellow, x: 150, y: 396, side: 180) {
            $0.pose.curl = 1.3; $0.rotation = simd_quatf(angle: -0.07, axis: SIMD3(0, 0, 1))
        }

        // pen on the desk: a looping arrow and a few words
        ctx.translateBy(x: 0, y: size.height); ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        let chalk = NSColor(srgbRed: 0.99, green: 0.98, blue: 0.93, alpha: 0.95)
        func write(_ s: String, _ size: CGFloat, centre: NSPoint, turn: CGFloat) {
            let a = NSAttributedString(string: s, attributes: [.font: NSFont(name: "ChalkboardSE-Light", size: size)!, .foregroundColor: chalk]), z = a.size()
            ctx.saveGState(); ctx.translateBy(x: centre.x, y: centre.y); ctx.rotate(by: turn); a.draw(at: NSPoint(x: -z.width / 2, y: -z.height / 2)); ctx.restoreGState()
        }
        write("peel me off, stick me to your Mac", 25, centre: NSPoint(x: 340, y: 50), turn: -0.012)

        // the stroke gets thinner towards its end, like the ticks do
        let pts = [(262.0, 196.0), (292, 158), (334, 152), (360, 178), (344, 208), (318, 196), (326, 162), (368, 148), (404, 164), (424, 190)].map { NSPoint(x: $0.0, y: $0.1) }
        let line = NSBezierPath(), per = 40, total = (pts.count - 1) * per
        for i in 0...total {
            let seg = min(i / per, pts.count - 2), t = CGFloat(i - seg * per) / CGFloat(per)
            let p0 = pts[max(0, seg - 1)], p1 = pts[seg], p2 = pts[seg + 1], p3 = pts[min(pts.count - 1, seg + 2)]
            func c(_ a: CGFloat, _ b: CGFloat, _ d: CGFloat, _ e: CGFloat) -> CGFloat { 0.5 * (2 * b + (d - a) * t + (2 * a - 5 * b + 4 * d - e) * t * t + (3 * b - a - 3 * d + e) * t * t * t) }
            let d = 4.2 - 1.2 * CGFloat(i) / CGFloat(total) + 0.35 * sin(CGFloat(i) / 23)
            line.appendOval(in: NSRect(x: c(p0.x, p1.x, p2.x, p3.x) - d / 2, y: c(p0.y, p1.y, p2.y, p3.y) - d / 2, width: d, height: d))
        }
        line.windingRule = .nonZero; chalk.setFill(); line.fill()
        let head = NSBezierPath(); head.lineWidth = 3.2; head.lineCapStyle = .round; head.lineJoinStyle = .round
        head.move(to: NSPoint(x: 402, y: 189)); head.curve(to: NSPoint(x: 425, y: 192), controlPoint1: NSPoint(x: 410, y: 191), controlPoint2: NSPoint(x: 418, y: 193))
        head.curve(to: NSPoint(x: 426, y: 167), controlPoint1: NSPoint(x: 427, y: 184), controlPoint2: NSPoint(x: 427, y: 175))
        chalk.setStroke(); head.stroke()
        return ctx.makeImage()!
    }
}
