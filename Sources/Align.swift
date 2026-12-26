import AppKit

/// Where notes hang straight next to each other. Only arithmetic; nothing here moves a note.
enum Align {
    static let step = Note.side + Note.gap
    static let reach: CGFloat = 60

    /// How far to shift the moving notes so they line up with their neighbours, or with the edge of
    /// the screen `v`. Each direction on its own; nil where nothing is near enough.
    static func snap(_ moving: [NSRect], to others: [NSRect], in v: NSRect) -> (x: CGFloat?, y: CGFloat?) {
        typealias Option = (shift: CGFloat?, cost: CGFloat)
        func options(_ low: (NSRect) -> CGFloat, _ across: (NSRect) -> CGFloat, _ from: CGFloat, _ to: CGFloat) -> [Option] {
            var all: [Option] = [(nil, reach + 30)]
            let lo = moving.map(low).min()!, hi = moving.map(low).max()! + Note.side
            func add(_ d: CGFloat, _ extra: CGFloat) { if abs(d) <= reach, lo + d >= from, hi + d <= to { all.append((d, abs(d) + extra)) } }
            for m in moving { for o in others {
                let d = low(o) - low(m), a = abs(across(o) - across(m)), far = hypot(d, a) * 0.02
                guard hypot(d, a) < step * 3.5 else { continue }
                add(d, far)                                                 // in one line with it
                if a < step + reach { add(d - step, far + 10); add(d + step, far + 10) }    // beside it
            } }
            add(from + Note.edge - lo, 14); add(to - Note.edge - hi, 14)
            return all
        }
        let xs = options({ $0.minX }, { $0.minY }, v.minX, v.maxX), ys = options({ $0.minY }, { $0.minX }, v.minY, v.maxY)
        var best: (x: CGFloat?, y: CGFloat?) = (nil, nil), cost = xs[0].cost + ys[0].cost
        for x in xs { for y in ys where x.cost + y.cost < cost {
            // never on top of another note
            guard !moving.contains(where: { m in others.contains { overlap(m.offsetBy(dx: x.shift ?? 0, dy: y.shift ?? 0), $0) } }) else { continue }
            best = (x.shift, y.shift); cost = x.cost + y.cost
        } }
        return best
    }

    /// The same notes in even rows, as near as possible to where they hang now and clear of the others.
    /// A row stays a row and a column stays a column; anything else becomes as square as it can be.
    static func grid(_ notes: [NSRect], around others: [NSRect], in v: NSRect) -> [NSPoint] {
        let n = notes.count
        guard n > 1 else { return notes.map(\.origin) }
        func most(_ room: CGFloat) -> Int { max(1, Int((room + Note.gap) / step)) }
        let xs = notes.map(\.minX), ys = notes.map(\.minY)
        let wide = xs.max()! - xs.min()!, tall = ys.max()! - ys.min()!
        let side = Int(Double(n).squareRoot().rounded(.up))
        var cols = wide >= tall ? side : (n + side - 1) / side
        if tall < Note.side / 2, wide >= tall, n <= most(v.width) { cols = n }
        else if wide < Note.side / 2, n <= most(v.height) { cols = 1 }
        cols = min(max(cols, (n + most(v.height) - 1) / most(v.height)), most(v.width))

        // from the top, a row at a time; each row from the left
        let down = notes.indices.sorted { notes[$0].minY > notes[$1].minY }
        var cell = Array(repeating: NSPoint.zero, count: n)
        for r in stride(from: 0, to: n, by: cols) {
            for (c, i) in down[r..<min(n, r + cols)].sorted(by: { notes[$0].minX < notes[$1].minX }).enumerated() {
                cell[i] = NSPoint(x: CGFloat(c) * step, y: -CGFloat(r / cols) * step)
            }
        }
        // the place that moves the notes least, on the screen
        let w = CGFloat(cols - 1) * step + Note.side, h = -cell.map(\.y).min()! + Note.side
        func fit(_ p: NSPoint) -> NSPoint {
            NSPoint(x: max(v.minX, min(p.x, v.maxX - w)), y: min(v.maxY - Note.side, max(p.y, v.minY + h - Note.side)))
        }
        func mean(_ d: (Int) -> CGFloat) -> CGFloat { (notes.indices.reduce(0) { $0 + d($1) } / CGFloat(n)).rounded() }
        let home = fit(NSPoint(x: mean { notes[$0].minX - cell[$0].x }, y: mean { notes[$0].minY - cell[$0].y }))
        func free(_ p: NSPoint) -> Bool {
            !cell.contains { c in others.contains { overlap(NSRect(x: p.x + c.x, y: p.y + c.y, width: Note.side, height: Note.side), $0) } }
        }
        var at = home
        if !free(home) {
            var near = CGFloat.infinity
            for x in stride(from: v.minX, through: v.maxX, by: 12) { for y in stride(from: v.minY, through: v.maxY, by: 12) {
                let p = fit(NSPoint(x: x, y: y)), d = hypot(p.x - home.x, p.y - home.y)
                if d < near, free(p) { near = d; at = p }
            } }
        }
        return cell.map { NSPoint(x: at.x + $0.x, y: at.y + $0.y) }
    }

    private static func overlap(_ a: NSRect, _ b: NSRect) -> Bool { a.insetBy(dx: 3, dy: 3).intersects(b.insetBy(dx: 3, dy: 3)) }
}
