import AppKit
import ApplicationServices

/// Finds the Trash in the Dock.
enum Dock {
    /// Trash icon in screen coordinates (origin lower left), or nil when the Dock is hidden.
    static func trash(on screen: NSScreen) -> NSRect? {
        if let t = ProcessInfo.processInfo.environment["STICKY_TEST_BIN"] { return NSRectFromString(t) }
        if AXIsProcessTrusted() {
            guard let r = exact() else { return nil }
            let seen = r.intersection(screen.frame)
            return seen.width * seen.height > r.width * r.height * 0.6 ? r : nil
        }
        return estimate(on: screen)
    }

    private static func exact() -> NSRect? {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
        func attr(_ e: AXUIElement, _ k: String) -> CFTypeRef? { var v: CFTypeRef?; AXUIElementCopyAttributeValue(e, k as CFString, &v); return v }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.4)
        for list in attr(app, kAXChildrenAttribute) as? [AXUIElement] ?? [] {
            for item in (attr(list, kAXChildrenAttribute) as? [AXUIElement] ?? []).reversed() where attr(item, kAXSubroleAttribute) as? String == "AXTrashDockItem" {
                var p = CGPoint.zero, s = CGSize.zero
                guard let pv = attr(item, kAXPositionAttribute), let sv = attr(item, kAXSizeAttribute) else { return nil }
                AXValueGetValue(pv as! AXValue, .cgPoint, &p); AXValueGetValue(sv as! AXValue, .cgSize, &s)
                let top = NSScreen.screens.first?.frame.maxY ?? 0
                return NSRect(x: p.x, y: top - p.y - s.height, width: s.width, height: s.height)
            }
        }
        return nil
    }

    /// Without the Accessibility permission: work out the Dock's length from its settings.
    private static func estimate(on screen: NSScreen) -> NSRect? {
        guard let d = UserDefaults(suiteName: "com.apple.dock"), !d.bool(forKey: "autohide") else { return nil }
        let f = screen.frame, v = screen.visibleFrame
        let side = d.string(forKey: "orientation") ?? "bottom"
        let thick = side == "left" ? v.minX - f.minX : side == "right" ? f.maxX - v.maxX : v.minY - f.minY
        guard thick > 12 else { return nil }
        func ids(_ k: String) -> [String] {
            (d.array(forKey: k) as? [[String: Any]] ?? []).map { (($0["tile-data"] as? [String: Any])?["bundle-identifier"] as? String) ?? UUID().uuidString }
        }
        let pinned = ids("persistent-apps")
        var apps = Set(pinned); apps.insert("com.apple.finder")
        for a in NSWorkspace.shared.runningApplications where a.activationPolicy == .regular { if let b = a.bundleIdentifier { apps.insert(b) } }
        if d.object(forKey: "show-recents") as? Bool ?? true { apps.formUnion(ids("recent-apps")) }
        let others = ids("persistent-others").count
        let room = side == "bottom" ? f.width : f.height
        let tile = min(thick * 0.86, room / (CGFloat(apps.count + others + 1) + 1))
        let length = tile * (CGFloat(apps.count + others + 1) + (apps.count > pinned.count + 1 ? 0.9 : 0.45))
        if side == "bottom" { return NSRect(x: f.midX + length / 2 - tile, y: f.minY + (thick - tile) / 2, width: tile, height: tile) }
        return NSRect(x: side == "left" ? f.minX + (thick - tile) / 2 : f.maxX - (thick + tile) / 2, y: f.midY - length / 2, width: tile, height: tile)
    }

    static var isHiddenByUser: Bool { UserDefaults(suiteName: "com.apple.dock")?.bool(forKey: "autohide") ?? false }

    static func askForAccess() {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }
}
