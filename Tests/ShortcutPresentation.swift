import AppKit
import Carbon.HIToolbox

// Compile in place of Main.swift with -D STASH_PRESENTATION_TEST. Use a fresh
// CFFIXED_USER_HOME. The host is a separate, short-lived full-screen app.
// Default mode sends Carbon events to THIS process only. Optional --system-chord
// tests a dedicated four-modifier shortcut with the temporary host in front.
@MainActor final class SpaceHost: NSObject, NSWindowDelegate {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 450),
                          styleMask: [.titled,.resizable,.closable], backing: .buffered, defer: false)
    var last = ""
    func run() {
        NSApp.setActivationPolicy(.regular)
        window.title = "Sixtwo Stash · Kiểm tra chế độ toàn màn hình"
        window.delegate = self
        window.collectionBehavior = [.fullScreenPrimary]
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        Task {
            try! await Task.sleep(for: .milliseconds(500))
            ShortcutPresentation.mark("ready")
            for _ in 0..<350 {
                try! await Task.sleep(for: .milliseconds(50))
                if ShortcutPresentation.has("finish") { break }
                if last == "", ShortcutPresentation.has("enter") {
                    last = "enter"
                    window.toggleFullScreen(nil)
                } else if last == "enter", ShortcutPresentation.has("leave") {
                    last = "leave"
                    window.toggleFullScreen(nil)
                }
            }
            NSApp.terminate(nil)
        }
        NSApp.run()
    }
    func windowDidEnterFullScreen(_ n: Notification) { ShortcutPresentation.mark("full") }
    func windowDidExitFullScreen(_ n: Notification) { ShortcutPresentation.mark("desktop") }
}

@main @MainActor struct ShortcutPresentation {
    static var systemHost: pid_t?
    static let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"]!)
    static func mark(_ name: String) { try! Data().write(to: root.appendingPathComponent(name)) }
    static func has(_ name: String) -> Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path) }
    static func pause(_ ms: Int) async { try! await Task.sleep(for: .milliseconds(ms)) }
    static func wait(_ name: String) async {
        for _ in 0..<100 {
            if has(name) { return }
            await pause(50)
        }
        fail("timeout " + name)
    }
    static func fail(_ reason: String) -> Never {
        mark("finish")
        print("FAILED", reason)
        exit(1)
    }
    static func send(_ key: SessionKey) async {
        if let pid = systemHost {
            for _ in 0..<40 {
                if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { break }
                await pause(30)
            }
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                  !IsSecureEventInputEnabled(), CGPreflightPostEventAccess(),
                  key.current == SessionKey.Combo(kVK_ANSI_B, cmdKey | controlKey | optionKey | shiftKey)
            else {
                print("host active", NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                      "secure input", IsSecureEventInputEnabled(), "post", CGPreflightPostEventAccess(),
                      "bound", key.current != nil)
                fail("test host lost focus or permission")
            }
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_B), keyDown: down)
                else { fail("test key event") }
                event.flags = [.maskCommand,.maskControl,.maskAlternate,.maskShift]
                event.post(tap: .cghidEventTap)
            }
            return
        }
        // Registration IDs change after each renewal. Use the current ID.
        guard key.liveID != 0 else { fail("binding lost") }
        var value = EventHotKeyID(signature:0x50535459, id:key.liveID)
        for kind in [kEventHotKeyPressed, kEventHotKeyReleased] {
            var e: EventRef?
            guard CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kind), GetCurrentEventTime(),
                              0, &e) == noErr, let e else { fail("event") }
            defer { ReleaseEvent(e) }
            guard SetEventParameter(e, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                MemoryLayout<EventHotKeyID>.size, &value) == noErr,
                SendEventToEventTarget(e, GetApplicationEventTarget()) == noErr else { fail("Carbon") }
        }
    }
    static func visible() -> BarPanel? {
        NSApp.windows.compactMap { $0 as? BarPanel }.first {
            $0.isVisible && $0.isOnActiveSpace && $0.isKeyWindow && $0.occlusionState.contains(.visible)
            && $0.alphaValue > 0.9 && !$0.ignoresMouseEvents && $0.contentView?.isHidden == false
            && ($0.contentView?.alphaValue ?? 0) > 0.9 && $0.screen != nil
        }
    }
    static func cycle(_ key: SessionKey, _ title: String, damage: Bool = false) async {
        await send(key)
        let start = ProcessInfo.processInfo.systemUptime
        for _ in 0..<30 {
            await pause(24)
            if visible() != nil { break }
        }
        print("became visible (ms)", Int(1000 * (ProcessInfo.processInfo.systemUptime - start)))
        guard let panel = visible() else {
            for panel in NSApp.windows where panel is BarPanel {
                print(panel.isVisible, panel.isOnActiveSpace, panel.isKeyWindow, panel.occlusionState, panel.frame,
                      panel.ignoresMouseEvents, panel.canBecomeKey, NSApp.keyWindow === panel, NSApp.keyWindow == nil,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == systemHost,
                      CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown))
            }
            fail(title+" open")
        }
        if damage {
            // Lose this window twice, including after the first re-order.
            for _ in 0..<10 {
                panel.orderOut(nil)
                await pause(36)
            }
            await pause(330)
            guard let fresh = visible(), fresh !== panel else { fail("rebuild") }
        }
        await pause(85)
        await send(key)
        await pause(360)
        guard !NSApp.windows.contains(where: { $0 is BarPanel && $0.isVisible }) else { fail(title+" close") }
        print("PASS",title)
    }
    static func run() async throws {
        precondition(ClipboardStore.localBase.path.hasPrefix(root.path + "/") && !Settings.shared.iCloudSync)
        let host = Process()
        host.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        host.arguments = ["--host"]
        try host.run()
        await wait("ready")
        let controller = AppController.shared
        controller.store.addCaptured(ClipItem(type: .text, text: "Sixtwo Stash"))
        let key = HotKeyCenter.shared.binding
        key.onTrigger = { controller.toggleBar() }
        HotKeyCenter.shared.start()
        guard key.current == SessionKey.Combo(kVK_ANSI_B, cmdKey) else { fail("default shortcut") }
        if CommandLine.arguments.contains("--system-chord") {
            guard key.change(to: .init(kVK_ANSI_B, cmdKey | controlKey | optionKey | shiftKey))
            else { fail("test chord unavailable") }
            systemHost = host.processIdentifier
        }
        await cycle(key,"Desktop")
        mark("enter")
        await wait("full")
        if systemHost != nil { await pause(550) }
        await cycle(key,"Full screen, on entry")
        await pause(720)
        await cycle(key,"Full screen, after renewal")
        mark("leave")
        await wait("desktop")
        if systemHost != nil { await pause(550) }
        await cycle(key,"Desktop, on return")
        await pause(740)
        await cycle(key,"Desktop, invisible window recovery",damage:true)
        await cycle(key,"Desktop, next open")
        await pause(1100)
        guard visible() == nil else { fail("unsolicited reopen") }
        key.reset()
        AppController.testBoard.releaseGlobally()
        mark("finish")
        await pause(350)
        exit(0)
    }
    static func main() {
        _ = NSApplication.shared
        if CommandLine.arguments.contains("--host") { SpaceHost().run(); return }
        NSApp.setActivationPolicy(.accessory)
        Task { try! await run() }
        NSApp.run()
    }
}
