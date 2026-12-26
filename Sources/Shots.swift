import AppKit
import simd

/// `Sticky --shots <dir>` renders the paper in all its states to PNG, for checking the look.
enum Shots {
    static func run(_ dir: String) {
        let cell: Float = 260
        let ink = PaperRenderer.shared.upload(sampleInk())
        func sheet(_ name: String, _ cols: Int, _ scenes: [PaperScene]) {
            let rows = (scenes.count + cols - 1) / cols, s: CGFloat = 2, c = CGFloat(cell)
            let ctx = CGContext(data: nil, width: cols * Int(c * s), height: rows * Int(c * s), bitsPerComponent: 8, bytesPerRow: 0, space: PaperRenderer.space, bitmapInfo: PaperRenderer.bgra)!
            ctx.setFillColor(CGColor(srgbRed: 0.80, green: 0.86, blue: 0.83, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
            for (i, var sc) in scenes.enumerated() {
                sc.center = SIMD2(cell / 2, cell / 2); if sc.ink == nil { sc.ink = ink }
                let im = PaperRenderer.shared.image(sc, points: CGSize(width: c, height: c), scale: s)
                ctx.draw(im, in: CGRect(x: CGFloat(i % cols) * c * s, y: CGFloat(rows - 1 - i / cols) * c * s, width: c * s, height: c * s))
            }
            save(ctx.makeImage()!, dir + "/" + name + ".png")
        }
        let tv = NoteTextView.make()
        func written(_ t: String, _ f: (inout PaperScene) -> Void = { _ in }) -> PaperScene {
            tv.contents = t; var s = PaperScene(); s.ink = PaperRenderer.shared.upload(tv.render(editing: false)); f(&s); return s
        }
        let done = "●kupi mleko in kruh za zajtrk\n○pokliči mamo\n●zalij rože"
        sheet("text", 3, [written("○"), written(done), written(done) { $0.pose.relief = 1; $0.color = NoteColor.pink.paper },
            written("Ideje za vikend:\n○Bled\n○savna\n●kino\nČe dežuje, ostanemo doma in pečemo piškote.") { $0.color = NoteColor.blue.paper },
            written(Array(repeating: "○nekaj dolgega za narediti danes", count: 9).joined(separator: "\n")) { $0.color = NoteColor.green.paper },
            written(done) { $0.color = NoteColor.orange.paper; $0.pose.relief = Note.ironed }])
        sheet("colors", 8, [Float(0), 1].flatMap { r in NoteColor.allCases.map { c in written(done) { $0.color = c.paper; $0.pose.relief = r } } })
        let ic = MenuBar.icon(18), big = CGContext(data: nil, width: 520, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: PaperRenderer.space, bitmapInfo: PaperRenderer.bgra)!
        big.setFillColor(CGColor(gray: 0.93, alpha: 1)); big.fill(CGRect(x: 0, y: 0, width: 520, height: 200))
        NSGraphicsContext.current = NSGraphicsContext(cgContext: big, flipped: false)
        MenuBar.icon(180).draw(in: NSRect(x: 10, y: 10, width: 180, height: 180)); ic.draw(in: NSRect(x: 240, y: 80, width: 36, height: 36))
        save(big.makeImage()!, dir + "/menubar.png")
        sheet("ticks", 2, [written("●kupi mleko\n●pokliči mamo\n●zalij rože\n●pošlji račun\n●pospravi mizo"),
            written("○kupi mleko\n○pokliči mamo\n●zalij rože\n●pošlji račun\n○pospravi mizo")])
        var n = Note(); n.text = done; tv.contents = done
        save(Trash.icon(n, ink: PaperRenderer.shared.upload(tv.render(editing: false))), dir + "/icon.png")
        func pose(_ f: (inout PaperPose) -> Void) -> PaperScene { var s = PaperScene(); f(&s.pose); return s }
        sheet("states", 3, [pose { _ in }, pose { $0.curl = 1.5 }, pose { $0.lift = 0.5 },
                            pose { $0.relief = 1 }, pose { $0.relief = 1; $0.variant = 1 }, pose { $0.relief = 0.16 }])
        for v in 0..<3 { sheet("crumple\(v)", 4, stride(from: 0, through: 1, by: 1.0 / 11).map { t in pose { $0.crumple = Float(t); $0.variant = v } }) }
        sheet("uncrumple", 4, stride(from: 1, through: 0, by: -1.0 / 11).map { t in pose { $0.crumple = Float(t); $0.relief = 1 } })
    }

    static func save(_ im: CGImage, _ path: String) {
        try! NSBitmapImageRep(cgImage: im).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    }

    static func sampleInk() -> CGContext {
        let ctx = CGContext(data: nil, width: 760, height: 760, bitsPerComponent: 8, bytesPerRow: 0, space: PaperRenderer.space, bitmapInfo: PaperRenderer.bgra)!
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        ("○ kupi mleko\n○ pokliči mamo\n○ zalij rože\n○ pošlji račun" as NSString).draw(in: NSRect(x: 80, y: 80, width: 620, height: 600),
            withAttributes: [.font: NSFont(name: "ChalkboardSE-Light", size: 68)!, .foregroundColor: NSColor(srgbRed: 0.25, green: 0.18, blue: 0.08, alpha: 0.88)])
        return ctx
    }
}
