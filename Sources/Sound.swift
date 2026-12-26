import AppKit

enum Sound: String, CaseIterable {
    case crumple, uncrumple, bin, pen, stick, smooth
    private static var cache: [Sound: NSSound] = [:]
    static var on: Bool {
        get { UserDefaults.standard.object(forKey: "sounds") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "sounds") }
    }
    static var played: [Sound] = []     // read by SelfTest
    func play(quiet: Bool = false) {
        Self.played.append(self)
        guard Self.on else { return }
        if Self.cache[self] == nil, let u = Bundle.main.url(forResource: rawValue, withExtension: "wav") { Self.cache[self] = NSSound(contentsOf: u, byReference: false) }
        guard let s = Self.cache[self] else { return }
        // sounds of several notes may overlap
        let one = s.isPlaying ? (s.copy() as? NSSound ?? s) : s
        one.volume = quiet ? 0.28 : 0.6; one.play()
    }
}
