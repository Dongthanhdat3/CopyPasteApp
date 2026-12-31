import AppKit
import Carbon.HIToolbox

// A real keyboard shortcut can reach the focused app even when CP cannot
// post events. Declare the payload on Command-down. The consumer requests
// the representation it needs when the user presses V.
private final class PromisedClip: NSObject, NSPasteboardItemDataProvider {
    let data: [NSPasteboard.PasteboardType: Data]
    let consumed: @Sendable () -> Void
    init(_ data: [NSPasteboard.PasteboardType: Data], consumed: @escaping @Sendable () -> Void) {
        self.data = data
        self.consumed = consumed
    }
    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem,
                    provideDataForType type: NSPasteboard.PasteboardType) {
        guard let value = data[type] else { return }
        item.setData(value, forType: type)
        consumed()
    }
}

@MainActor
final class NativePaste {
    private let board: NSPasteboard
    private var providers = [PromisedClip]()
    private var generation = 0
    private var change = -1
    private var timer: Timer?
    private var shortcuts = [EventHotKeyRef]()
    // NSPasteboardItem is single-use after writeObjects. Keep the ordered
    // representations, never the writer, across cancelled Command chords.
    private typealias Snapshot = [[(NSPasteboard.PasteboardType, Data)]]
    private var original: Snapshot?
    private var lastIDs = [UUID]()
    private var releaseTime: TimeInterval?
    private var targetPID: pid_t = 0
    private var targetID: String?
    private var consumed = false
    private weak var panel: BarPanel?
    private var host: AppController { .shared }
    var active: Bool { panel != nil }

    init(board: NSPasteboard = .general) { self.board = board }

    private var priorChange = -1
    private var cached: Snapshot?

    // Snapshot standard data once when the bar opens. Never request promised
    // files, concealed types or remote data to implement a cancelled chord.
    func cacheOriginal() {
        priorChange = board.changeCount
        cached = nil
        guard let items = board.pasteboardItems, !items.isEmpty else { return }
        let allowed: Set<NSPasteboard.PasteboardType> = [
            .string, .html, .rtf, .URL, .fileURL, .png, .tiff, .color,
            .init("org.nspasteboard.source"), .init("NSStringPboardType"),
            .init("NeXT Rich Text Format v1.0 pasteboard type"),
            .init("public.utf16-plain-text"), .init("public.utf16-external-plain-text"),
            .init("Apple HTML pasteboard type"), .init("NeXT TIFF v4.0 pasteboard type")
        ]
        guard items.allSatisfy({ $0.types.allSatisfy(allowed.contains) }) else { return }
        var copies = Snapshot()
        for item in items {
            var backup: [(NSPasteboard.PasteboardType, Data)] = []
            for type in item.types {
                guard let bytes = item.data(forType: type) else { return }
                backup.append((type, bytes))
            }
            guard !backup.isEmpty else { return }
            copies.append(backup)
        }
        guard board.changeCount == priorChange else { return }
        cached = copies
    }

    func discardOriginal() {
        cached = nil
        priorChange = -1
    }

    private func representations(_ items: [ClipItem]) -> [[NSPasteboard.PasteboardType: Data]] {
        let steps = MediaBatch.delivery(ClipComposer.steps(for: items), to: targetID, direct: false)
        // Only offer the picture fragment. A scratch board can synthesize
        // empty plain text for inline pictures and some editors select that.
        if steps.count == 1, let clip = steps.first, clip.type == .richText,
           clip.text == nil, let rtf = clip.rtfData {
            return [[.rtf: rtf]]
        }
        if steps.count == 1, let table = steps.first, table.type == .table {
            return [Dictionary(uniqueKeysWithValues: TableClip.formats(table))]
        }
        if steps.count == 1, let group = steps.first, group.type == .file, group.fileURLs.count > 1 {
            let urls = FinderMedia.resolved(group).compactMap { URL(string: $0) }.filter(\.isFileURL)
            guard urls.count == group.fileURLs.count else { return [] }
            return urls.map { [.fileURL: Data($0.absoluteString.utf8)] }
        }
        // Keep the most common case entirely in memory on the key path.
        if steps.count == 1, let clip = steps.first, let text = clip.text,
           [.text, .link, .richText].contains(clip.type) {
            var values: [NSPasteboard.PasteboardType: Data] = [.string: Data(text.utf8)]
            values[.rtf] = clip.rtfData
            values[.html] = clip.htmlData
            return [values]
        }
        let scratch = NSPasteboard.withUniqueName()
        defer { scratch.releaseGlobally() }
        PasteService.copy(steps, to: scratch)
        return (scratch.pasteboardItems ?? []).compactMap { src in
            var data = [NSPasteboard.PasteboardType: Data]()
            for type in src.types where type.rawValue != "org.nspasteboard.source" {
                data[type] = src.data(forType: type)
            }
            return data.isEmpty ? nil : data
        }
    }

    private func prepare(_ items: [ClipItem]) -> Bool {
        guard !items.isEmpty else { return false }
        let revision = generation + 1
        let payloads = representations(items).map { data in
            return PromisedClip(data) { [weak self] in
                DispatchQueue.main.async {
                    guard let self, self.active, self.generation == revision else { return }
                    self.consumed = true
                }
            }
        }
        guard !payloads.isEmpty else { return false }
        let output = payloads.map { payload in
            let item = NSPasteboardItem()
            item.setDataProvider(payload, forTypes: Array(payload.data.keys))
            item.setString("vn.cp.clipboard", forType: .init("org.nspasteboard.source"))
            item.setString("1", forType: .init("org.nspasteboard.TransientType"))
            return item
        }
        generation = revision
        providers = payloads
        consumed = false
        lastIDs = items.map(\.id)
        board.prepareForNewContents(with: .currentHostOnly)
        let success = board.writeObjects(output)
        change = board.changeCount
        host.monitor.suppressUntilChangeCount = change
        return success
    }

    func begin(panel: BarPanel, target: NSRunningApplication) {
        guard !active, panel.isKeyWindow, target.isActive, !target.isTerminated else { return }
        let selection = host.store.selectedItems
        guard !selection.isEmpty else { return }
        self.panel = panel
        targetPID = target.processIdentifier
        targetID = target.bundleIdentifier
        releaseTime = nil
        // Give the physical key back to the field before reordering views,
        // registering temporary commands or touching the clipboard.
        panel.yieldToEditor = true
        panel.orderOut(nil)
        let initial = board.changeCount
        original = initial == priorChange ? cached : nil
        guard prepare(selection) else {
            self.panel = nil
            panel.yieldToEditor = false
            panel.makeKeyAndOrderFront(nil)
            return
        }
        reserveCommands()
        panel.orderFrontRegardless()
        let clock = Timer(timeInterval: 1.0/90, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer = clock
        RunLoop.main.add(clock, forMode: .common)
    }

    func finishPendingRelease() {
        if releaseTime != nil { finish(restoreFocus: false) }
    }

    func selectionChanged() {
        guard active, board.changeCount == change else { return }
        let selection = host.store.selectedItems
        if selection.map(\.id) != lastIDs { _ = prepare(selection) }
    }

    private func tick() {
        guard active else { return }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == targetPID,
              board.changeCount == change else { host.hideBar(); return }
        if NSEvent.modifierFlags.contains(.command) {
            releaseTime = nil
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if releaseTime == nil {
            releaseTime = now
            releaseCommands()
            // Retain promised data briefly for slow consumers, but restore
            // keyboard navigation immediately after an unused Command key.
            if !consumed, let panel, panel.isVisible {
                panel.yieldToEditor = false
                panel.makeKey()
            }
        }
        if consumed {
            let selected = host.store.selectedItems
            finish(restoreFocus: false)
            host.hideBar()
            if Settings.shared.promoteOnPaste { host.store.promoteCopiedItems(selected) }
            if Settings.shared.playSound { ClipSound.paste.play() }
        // Chromium may request the promised data after Command has lifted.
        // This grace period only applies when no consumer has read it yet.
        } else if now - (releaseTime ?? now) > 0.42 {
            finish(restoreFocus: true)
        }
    }

    func finish(restoreFocus: Bool) {
        guard let panel else { return }
        timer?.invalidate()
        timer = nil
        releaseCommands()
        self.panel = nil
        generation += 1
        if (consumed || original == nil), board.changeCount == change {
            // Resolve promised bytes so the pasted data survives quitting CP.
            let copies = providers.map { payload in
                let item = NSPasteboardItem()
                for (type, data) in payload.data { item.setData(data, forType: type) }
                item.setString("vn.cp.clipboard", forType: .init("org.nspasteboard.source"))
                return item
            }
            board.prepareForNewContents(with: .currentHostOnly)
            board.writeObjects(copies)
            host.monitor.suppressUntilChangeCount = board.changeCount
        } else if board.changeCount == change, let original {
            let writers = original.compactMap { values -> NSPasteboardItem? in
                let writer = NSPasteboardItem()
                for (type, data) in values {
                    guard writer.setData(data, forType: type) else { return nil }
                }
                return writer
            }
            if writers.count == original.count, !writers.isEmpty, board.changeCount == change {
                board.prepareForNewContents(with: .currentHostOnly)
                if board.writeObjects(writers) {
                    priorChange = board.changeCount
                }
                host.monitor.suppressUntilChangeCount = board.changeCount
            }
        }
        if board.changeCount != change { providers.removeAll() }
        original = nil
        panel.yieldToEditor = false
        if restoreFocus && panel.isVisible { panel.makeKey() }
    }

    // Reserve only the bar's own commands for this chord. V always belongs
    // to the target. No keyboard event tap and no global key logging.
    private func reserveCommands() {
        for key in [kVK_ANSI_C, kVK_Delete, kVK_ANSI_Z, kVK_LeftArrow, kVK_RightArrow,
                    kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                    kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9] {
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x43504E50, id: UInt32(key))
            if RegisterEventHotKey(UInt32(key), UInt32(cmdKey), id, GetApplicationEventTarget(), 0, &ref) == noErr,
               let ref { shortcuts.append(ref) }
        }
    }
    private func releaseCommands() {
        for ref in shortcuts { UnregisterEventHotKey(ref) }
        shortcuts.removeAll()
    }
    func route(_ key: UInt16) {
        guard active, NSWorkspace.shared.frontmostApplication?.processIdentifier == targetPID else { return }
        finish(restoreFocus: true)
        host.performCardCommand(key)
    }
}
