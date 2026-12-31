import SwiftUI
import AppKit
import Carbon.HIToolbox

struct HotkeyRecorderView: View {
    @Bindable private var settings = Settings.shared
    @ObservedObject private var shortcut=HotKeyCenter.shared.binding
    @CPState private var conflict=false
    @CPState private var recording = false
    @CPState private var monitor: Any?

    var body: some View {
        Button {
            recording ? stop() : start()
        } label: {
            Text(recording ? String(localized: "Nhấn tổ hợp phím…") : settings.hotkeyDisplay)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .frame(minWidth: 90)
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(recording ? Color.accentColor.opacity(0.2) : Color(NSColor.controlBackgroundColor),
                            in: RoundedRectangle(cornerRadius: 7))
                .overlay(
                    RoundedRectangle(cornerRadius: 7)
                        .strokeBorder(recording ? Color.accentColor : Color.secondary.opacity(0.3))
                )
        }
        .buttonStyle(.plain)
        .onDisappear(perform: stop)
        .alert("Phím tắt đang được sử dụng",isPresented:$conflict) {
            Button("Đóng",role:.cancel){}
        } message:{Text("Sixtwo Stash giữ phím tắt trước đó. Hãy chọn tổ hợp khác.")}
        if shortcut.unavailable {
            Text("Phím tắt đang bận. Sixtwo Stash sẽ thử lại.").font(.caption).foregroundStyle(.orange)
        }
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            guard event.type == .keyDown else { return event }
            if event.keyCode==53 { stop();return nil }
            let mods = carbonModifiers(from: event.modifierFlags)
            if mods & (cmdKey | controlKey | optionKey) == 0 {
                NSSound.beep(); return nil
            }
            stop()
            if !HotKeyCenter.shared.record(code:Int(event.keyCode),mods:mods) {conflict=true}
            return nil
        }
    }

    private func stop() {
        recording = false
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
    }

    private func carbonModifiers(from flags: NSEvent.ModifierFlags) -> Int {
        var m = 0
        if flags.contains(.command) { m |= cmdKey }
        if flags.contains(.shift)   { m |= shiftKey }
        if flags.contains(.option)  { m |= optionKey }
        if flags.contains(.control) { m |= controlKey }
        return m
    }
}
