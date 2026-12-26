import Foundation

/// Remembers what was thrown away together, so it can be brought back the same way, last throw first.
final class Thrown {
    struct Item: Codable { var id: UUID; var file: URL }
    private struct Batch: Codable { var id: UUID; var items: [Item] }
    private var batches: [Batch]
    private let store = Store.shared.folder.appendingPathComponent("thrown.json")

    init() { batches = (try? Data(contentsOf: store)).flatMap { try? JSONDecoder().decode([Batch].self, from: $0) } ?? [] }
    private func save() { if let d = try? JSONEncoder().encode(batches) { try? d.write(to: store, options: .atomic) } }

    func add(_ item: Item, throwID: UUID) {
        if batches.last?.id == throwID { batches[batches.count - 1].items.append(item) }
        else { batches.append(Batch(id: throwID, items: [item])) }
        if batches.count > 50 { batches.removeFirst() }
        save()
    }

    /// Forgets notes that have left the Trash: emptied, or already dragged back by hand.
    private func tidy() {
        let before = batches.flatMap(\.items).count
        for i in batches.indices { batches[i].items.removeAll { !FileManager.default.fileExists(atPath: $0.file.path) } }
        batches.removeAll { $0.items.isEmpty }
        if batches.flatMap(\.items).count != before { save() }
    }

    var lastCount: Int { tidy(); return batches.last?.items.count ?? 0 }

    /// Takes the last throw out of the Trash into `folder` and returns its files.
    func takeLast(to folder: URL) -> [URL] {
        tidy()
        guard let last = batches.popLast() else { return [] }
        let fm = FileManager.default
        var out: [URL] = [], stuck: [Item] = []
        for item in last.items {
            var to = folder.appendingPathComponent(item.file.lastPathComponent), n = 2
            while fm.fileExists(atPath: to.path) { to = folder.appendingPathComponent("\(n) " + item.file.lastPathComponent); n += 1 }
            guard (try? fm.moveItem(at: item.file, to: to)) != nil else { stuck.append(item); continue }
            // the Trash may hold another file under the same name by now
            if Trash.read(to)?.id == item.id { out.append(to) } else { try? fm.moveItem(at: to, to: item.file) }
        }
        if !stuck.isEmpty { batches.append(Batch(id: last.id, items: stuck)) }
        save()
        return out
    }
}
