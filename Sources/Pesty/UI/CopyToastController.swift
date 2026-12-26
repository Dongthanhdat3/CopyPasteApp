import AppKit
import SwiftUI

/// Keep each player alive and rewind it when two copies arrive in quick
/// succession. Some systems only resolve these names via the sound file.
@MainActor
final class ClipSound {
    static let copy = ClipSound("Tink")
    static let paste = ClipSound("Pop")
    private let sound: NSSound?

    private init(_ name: String) {
        sound = NSSound(named: NSSound.Name(name))
            ?? NSSound(contentsOfFile: "/System/Library/Sounds/\(name).aiff", byReference: false)
    }

    func play() {
        guard let sound else { NSSound.beep(); return }
        if sound.isPlaying { sound.stop() }
        sound.currentTime = 0
        if !sound.play() { NSSound.beep() }
    }
}

@MainActor
final class CopyToastController {
    private let panel: NSPanel
    private let host: NSHostingView<CopyToastView>
    private var generation = 0
    private var dismissWorkItem: DispatchWorkItem?

    init() {
        host = NSHostingView(rootView: CopyToastView(message: "", symbol: ""))
        host.sizingOptions = .intrinsicContentSize
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 236, height: 48),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.contentView = host
    }

    /// A notice sized to its text; the default is the plain copy confirmation.
    func show(message: String = "Đã sao chép",
              symbol: String = "checkmark.circle.fill",
              linger: TimeInterval = 1.25) {
        dismissWorkItem?.cancel()
        generation &+= 1
        let ticket = generation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let screen else { return }

        host.rootView = CopyToastView(message: message, symbol: symbol)
        let size = host.intrinsicContentSize
        if size.width > 0, size.height > 0 { panel.setContentSize(size) }
        let frame = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.minY + 34))
        if !panel.isVisible { panel.alphaValue = 0 }
        panel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            panel.animator().alphaValue = 1
        }

        let dismiss = DispatchWorkItem { [weak self] in
            guard let self, self.generation == ticket else { return }
            self.dismiss(ticket)
        }
        dismissWorkItem = dismiss
        DispatchQueue.main.asyncAfter(deadline: .now() + linger, execute: dismiss)
    }

    private func dismiss(_ ticket: Int) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.18
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.generation == ticket else { return }
                self.panel.orderOut(nil)
            }
        })
    }
}

private struct CopyToastView: View {
    let message: String
    let symbol: String

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.selection)
            Text(message)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(.regularMaterial, in: Capsule(style: .continuous))
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(.white.opacity(0.28))
        }
    }
}
