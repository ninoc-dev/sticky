import AppKit
import CoreServices
import simd

/// A thrown note is a real file in the real Trash. Its icon is the crumpled paper itself.
enum Trash {
    static let ext = "sticky"

    /// Writes the file with its picture; the slow part, done while the paper is being crumpled.
    static func prepare(_ note: Note, icon im: CGImage) -> URL? {
        let fm = FileManager.default
        var n = note; n.relief = 1
        guard let data = try? JSONEncoder().encode(n) else { return nil }
        var url = Store.shared.thrown.appendingPathComponent(n.title).appendingPathExtension(ext), i = 2
        while fm.fileExists(atPath: url.path) { url = Store.shared.thrown.appendingPathComponent("\(n.title) \(i)").appendingPathExtension(ext); i += 1 }
        guard (try? data.write(to: url)) != nil else { return nil }
        NSWorkspace.shared.setIcon(NSImage(cgImage: im, size: NSSize(width: 512, height: 512)), forFile: url.path, options: [])
        var v = URLResourceValues(); v.hasHiddenExtension = true
        try? url.setResourceValues(v)
        return url
    }

    static func icon(_ note: Note, ink: MTLTexture) -> CGImage {
        var s = PaperScene()
        s.pose = PaperPose(variant: note.variant, crumple: 0.345, relief: 1)
        s.color = note.color.paper; s.ink = ink; s.side = 236; s.center = SIMD2(127, 126)
        return PaperRenderer.shared.image(s, points: CGSize(width: 256, height: 256), scale: 4)
    }

    static func read(_ url: URL) -> Note? { (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Note.self, from: $0) } }
}

/// Tells us when files change in a few folders.
final class FolderWatcher {
    private var stream: FSEventStreamRef?
    private let changed: () -> Void
    init(_ folders: [URL], changed: @escaping () -> Void) {
        self.changed = changed
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        stream = FSEventStreamCreate(nil, { _, info, _, _, _, _ in
            Unmanaged<FolderWatcher>.fromOpaque(info!).takeUnretainedValue().changed()
        }, &ctx, folders.map(\.path) as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.08, FSEventStreamCreateFlags(kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagFileEvents))
        if let stream { FSEventStreamSetDispatchQueue(stream, .main); FSEventStreamStart(stream) }
    }
    deinit { if let stream { FSEventStreamStop(stream); FSEventStreamInvalidate(stream); FSEventStreamRelease(stream) } }
}
