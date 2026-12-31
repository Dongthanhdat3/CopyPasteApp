import AppKit
import SwiftUI

struct ClipCardInteractions: ViewModifier {
    let select: () -> Void
    let extendSelection: () -> Void
    let toggleSelection: () -> Void
    let paste: () -> Void

    private var modifiers: NSEvent.ModifierFlags {
        (NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags)
            .intersection([.command, .shift, .control, .option])
    }

    private func click() {
        let flags = modifiers
        if flags.contains(.control) { return }
        if flags.contains(.command) {
            toggleSelection()
        } else if flags.contains(.shift) {
            extendSelection()
        } else {
            select()
        }
    }

    func body(content: Content) -> some View {
        content
            .onTapGesture(count: 2) {
                guard modifiers.isEmpty else { return }
                paste()
            }
            .simultaneousGesture(TapGesture().onEnded { click() })
    }
}
