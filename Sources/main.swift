import AppKit

if let i = CommandLine.arguments.firstIndex(of: "--shots") { Shots.run(CommandLine.arguments[i + 1]); exit(0) }

if let i = CommandLine.arguments.firstIndex(of: "--dmg-art") { InstallerArt.run(CommandLine.arguments[i + 1]); exit(0) }

let app = NSApplication.shared
let desk = Desk()
app.delegate = desk
app.setActivationPolicy(.accessory)
app.run()
