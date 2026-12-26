import AppKit
import simd

enum NoteColor: String, Codable, CaseIterable {
    case red, orange, yellow, green, turquoise, blue, purple, pink    // a rainbow, like the tags in Finder
    var paper: SIMD3<Float> {
        switch self {
        case .yellow: SIMD3(0.96, 0.87, 0.29)
        case .pink: SIMD3(0.98, 0.62, 0.74)
        case .blue: SIMD3(0.56, 0.80, 0.94)
        case .green: SIMD3(0.71, 0.88, 0.47)
        case .orange: SIMD3(1.00, 0.71, 0.38)
        case .red: SIMD3(0.97, 0.53, 0.48)
        case .turquoise: SIMD3(0.49, 0.86, 0.78)
        case .purple: SIMD3(0.77, 0.68, 0.95)
        }
    }
    var swatch: NSColor { NSColor(srgbRed: CGFloat(paper.x), green: CGFloat(paper.y), blue: CGFloat(paper.z), alpha: 1) }
}

/// The whole note. The same JSON is what lies in the Trash as a `.sticky` file.
struct Note: Codable, Identifiable {
    var id = UUID()
    var text = String(Mark.open)
    var color = NoteColor.yellow
    var variant = Int.random(in: 0..<CrumpleClip.count)
    var relief: Float = 0           // 0 fresh, 1 was a ball, `Note.ironed` after smoothing
    var x: Double = 0, y: Double = 0 // lower left corner of the paper, screen coordinates

    static let side: CGFloat = 190
    static let gap: CGFloat = 24            // between neighbours; a paper tab fits in it
    static let edge: CGFloat = 22           // to the edge of the screen
    static let ironed: Float = 0.26

    var lines: [Substring] { text.split(separator: "\n", omittingEmptySubsequences: false) }
    /// At least one item, and every item that says something is ticked off.
    var isDone: Bool {
        let items = lines.filter { $0.first == Mark.open || $0.first == Mark.done }.filter { !$0.dropFirst().allSatisfy(\.isWhitespace) }
        return !items.isEmpty && items.allSatisfy { $0.first == Mark.done }
    }
    var title: String {
        let first = lines.map { $0.filter { $0 != Mark.open && $0 != Mark.done }.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
        let clean = (first ?? "Sticky note").replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return String(clean.drop { $0 == "." }.prefix(40)).trimmingCharacters(in: .whitespaces).isEmpty ? "Sticky note" : String(clean.drop { $0 == "." }.prefix(40))
    }
}

/// Characters that mark a checklist line. They are drawn by hand, see NoteTextView.
enum Mark {
    static let open: Character = "○", done: Character = "●"
    static func isMark(_ c: unichar) -> Bool { c == 0x25CB || c == 0x25CF }
}

final class Store {
    static let shared = Store()
    let folder: URL
    /// Thrown notes leave from here, so Finder's "Put Back" returns them here and we notice.
    let thrown: URL
    private var pending: DispatchWorkItem?

    private init() {
        let base = ProcessInfo.processInfo.environment["STICKY_HOME"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Sticky")
        folder = base; thrown = base.appendingPathComponent("Thrown")
        try? FileManager.default.createDirectory(at: thrown, withIntermediateDirectories: true)
    }

    private var file: URL { folder.appendingPathComponent("notes.json") }

    func load() -> [Note] {
        guard let d = try? Data(contentsOf: file) else { return [] }
        if let n = try? JSONDecoder().decode([Note].self, from: d) { return n }
        // never overwrite something we could not read
        try? FileManager.default.moveItem(at: file, to: folder.appendingPathComponent("notes-unreadable-\(Int(Date().timeIntervalSince1970)).json"))
        return []
    }
    @discardableResult func save(_ notes: [Note]) -> Bool {
        pending?.cancel(); pending = nil
        guard let d = try? JSONEncoder().encode(notes) else { return false }
        return (try? d.write(to: file, options: .atomic)) != nil
    }
    func saveSoon(_ notes: @escaping () -> [Note]) {
        pending?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.save(notes()) }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }
}
