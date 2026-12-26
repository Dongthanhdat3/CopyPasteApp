import AppKit
import Carbon.HIToolbox

@main
struct CPMain {
    static func main() {
        let app = CPApplication.shared
        if let id = Bundle.main.bundleIdentifier, id == "vn.cp.clipboard",
           let other = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: {
             !$0.isTerminated && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && $0.isFinishedLaunching
           }) {
            other.activate()
            return
        }
        let delegate = AppController.shared
        app.delegate = delegate
        app.run()
    }
}

final class CPApplication: NSApplication {
    // Releasing Shift after ⌘⇧V also delivers a flagsChanged event with ⌘
    // still down. That must never hand keyboard focus back to the target.
    static func beginsCommand(_ event: NSEvent) -> Bool {
        event.type == .flagsChanged
            && (event.keyCode == kVK_Command || event.keyCode == kVK_RightCommand)
            && event.modifierFlags.contains(.command)
    }

    override func sendEvent(_ event: NSEvent) {
        if Self.beginsCommand(event) {
            AppController.shared.commandPressed(event.modifierFlags)
        }
        if event.type == .keyDown, (event.window ?? keyWindow) is BarPanel,
           AppController.shared.handleBarKey(event) == nil { return }
        super.sendEvent(event)
    }
}
