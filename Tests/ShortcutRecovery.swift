import AppKit
import Carbon.HIToolbox

// Link only SessionKey.swift. Exercise the handler using a temporary
// four-modifier chord without taking over the user's live shortcut.
@main struct ShortcutRecovery {
  @MainActor static func main() {
    _ = NSApplication.shared
    let key = SessionKey(0x43505453)
    let mods = cmdKey | controlKey | optionKey | shiftKey
    let combo = SessionKey.Combo(kVK_ANSI_B, mods)
    key.start(combo)
    defer { key.reset() }
    precondition(key.current == combo && !key.unavailable)
    var count = 0
    key.onTrigger = { count += 1 }
    func run(_ interval: Double) {
      RunLoop.main.run(until: Date(timeIntervalSinceNow: interval))
    }
    key.receive(press: true)
    key.receive(press: true)
    run(0.12)
    precondition(count == 1)
    // No key-up between presses. The physical chord has ended.
    key.receive(press: true)
    key.receive(press: false)
    run(0.05)
    precondition(count == 2)
    key.renew()
    key.renew()
    for _ in 0..<20 {
      key.receive(press: true)
      key.receive(press: false)
    }
    run(0.75)
    precondition(count == 22 && key.current == combo)
    key.renew()
    run(0.75)
    precondition(key.current == combo && !key.unavailable)
    NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    run(0.72)
    precondition(key.current == combo && !key.unavailable)
    key.checkDelivery()
    key.receive(press: true)
    key.receive(press: false)
    run(0.1)
    precondition(count == 23)
    key.checkDelivery()
    key.checkDelivery()
    run(0.13)
    precondition(count == 24)
    key.checkDelivery()
    key.receive(press: true)
    key.reset()
    run(0.08)
    precondition(count == 24 && key.current == nil)
    print("Shortcut: repeat, missed release, 20 quick chords, wake, Space, missed and duplicate delivery, reset OK")
  }
}
