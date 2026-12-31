import AppKit
import Carbon.HIToolbox

/// How a clip's content is written to the pasteboard when pasting.
enum PasteFormat {
    /// The clip exactly as captured.
    case original
    /// Text only, all formatting removed.
    case plainText
    /// Bold, italic, underline, and links survive; fonts, sizes, and colors
    /// are normalized away.
    case cleanFormatting
    /// Rich content converted to Markdown text.
    case markdown
}

@MainActor
enum PasteService {
    static var canSendPaste: Bool {
        #if MAS
        false
        #else
        AXIsProcessTrusted() && CGPreflightPostEventAccess()
        #endif
    }

    private static let sourceType = NSPasteboard.PasteboardType("org.nspasteboard.source")
    private static let packagedBundleID = "vn.cp.clipboard"

    /// How long the target app gets to read one clip of a multi-clip paste
    /// before the next one replaces it on the pasteboard. Nothing reports
    /// that a paste was consumed, so this errs on the side of a slow app.
    private static let sequenceInterval: TimeInterval = 0.3
    /// Bumped by every paste, so a sequence still in flight stops rather
    /// than interleaving with the paste that followed it.
    private static var sequenceGeneration = 0

    private static func markSource(of item: ClipItem, on pasteboard: NSPasteboard) {
        let source = item.sourceBundleID ?? Bundle.main.bundleIdentifier ?? packagedBundleID
        pasteboard.setString(source, forType: sourceType)
    }

    @discardableResult
    static func copy(_ item: ClipItem,
                     format: PasteFormat = .original,
                     to pasteboard: NSPasteboard = .general) -> Int {
        switch format {
        case .plainText:
            if let text = item.plainText {
                pasteboard.clearContents()
                pasteboard.setString(text, forType: .string)
                markSource(of: item, on: pasteboard)
                return pasteboard.changeCount
            }
        case .cleanFormatting:
            if let rtf = FormatConverter.cleanedRTF(for: item) {
                pasteboard.clearContents()
                pasteboard.setData(rtf, forType: .rtf)
                if let text = item.plainText { pasteboard.setString(text, forType: .string) }
                markSource(of: item, on: pasteboard)
                return pasteboard.changeCount
            }
            // No rich source to clean: plain text is the honest result.
            if item.plainText != nil {
                return copy(item, format: .plainText, to: pasteboard)
            }
        case .markdown:
            if let markdown = FormatConverter.markdown(for: item) {
                pasteboard.clearContents()
                pasteboard.setString(markdown, forType: .string)
                markSource(of: item, on: pasteboard)
                return pasteboard.changeCount
            }
            if item.plainText != nil {
                return copy(item, format: .plainText, to: pasteboard)
            }
        case .original:
            break
        }
        if item.type == .image {
            guard let img = ClipboardStore.shared.loadImage(for: item) else {
                return pasteboard.changeCount
            }
            pasteboard.clearContents()
            pasteboard.writeObjects([img])
            markSource(of: item, on: pasteboard)
            return pasteboard.changeCount
        }
        if item.type == .file {
            let urls = FinderMedia.resolved(item).compactMap { URL(string: $0) }.filter(\.isFileURL)
            guard !urls.isEmpty, urls.count == item.fileURLs.count else { return pasteboard.changeCount }
            // Declare every URL before publishing the batch. A board-level
            // text fallback lets an editor choose the first filename instead.
            let files = urls.map { url in
                let writer = NSPasteboardItem()
                writer.setString(url.absoluteString, forType: .fileURL)
                if urls.count == 1, let name = item.text { writer.setString(name, forType: .string) }
                writer.setString(item.sourceBundleID ?? packagedBundleID, forType: sourceType)
                return writer
            }
            pasteboard.clearContents()
            pasteboard.writeObjects(files)
            return pasteboard.changeCount
        }
        pasteboard.clearContents()
        switch item.type {
        case .image, .file:
            break
        case .color:
            if let hex = item.colorHex, let c = NSColor(hex: hex) {
                pasteboard.writeObjects([c])
                pasteboard.setString(hex, forType: .string)
            }
        case .table:
            for (type, data) in TableClip.formats(item) { pasteboard.setData(data, forType: type) }
        case .richText:
            if let html = item.htmlData { pasteboard.setData(html, forType: .html) }
            if let rtf = item.rtfData { pasteboard.setData(rtf, forType: .rtf) }
            if let t = item.text { pasteboard.setString(t, forType: .string) }
        case .text, .link:
            if let html = item.htmlData { pasteboard.setData(html,forType:.html) }
            if let t = item.text { pasteboard.setString(t, forType: .string) }
        }
        markSource(of: item, on: pasteboard)
        return pasteboard.changeCount
    }

    /// Writes several clips as separate pasteboard items in one change, for
    /// when they cannot be pasted one at a time: a copy, or a paste without
    /// direct-paste access. Apps that read every item get them all; the rest
    /// take the first.
    @discardableResult
    static func copy(_ steps: [ClipItem], to pasteboard: NSPasteboard = .general) -> Int {
        guard steps.count > 1 else {
            return steps.first.map { copy($0, to: pasteboard) } ?? pasteboard.changeCount
        }
        let writers = steps.flatMap(writers(for:))
        guard !writers.isEmpty else { return pasteboard.changeCount }
        pasteboard.clearContents()
        pasteboard.writeObjects(writers)
        pasteboard.setString(Bundle.main.bundleIdentifier ?? packagedBundleID, forType: sourceType)
        return pasteboard.changeCount
    }

    private static func writers(for item: ClipItem) -> [NSPasteboardWriting] {
        switch item.type {
        case .image:
            return ClipboardStore.shared.loadImage(for: item).map { [$0] } ?? []
        case .file:
            return FinderMedia.resolved(item).compactMap { URL(string: $0) as NSURL? }
        case .table:
            let writer = NSPasteboardItem()
            for (type, data) in TableClip.formats(item) { writer.setData(data, forType: type) }
            return [writer]
        case .richText:
            let writer = NSPasteboardItem()
            if let html = item.htmlData { writer.setData(html, forType: .html) }
            if let rtf = item.rtfData { writer.setData(rtf, forType: .rtf) }
            if let text = item.text { writer.setString(text, forType: .string) }
            return [writer]
        case .text, .link, .color:
            return item.plainText.map { [$0 as NSString] } ?? []
        }
    }

    static func paste(_ item: ClipItem,
                      into targetApp: NSRunningApplication?,
                      monitor: ClipboardMonitor,
                      format: PasteFormat = .original, direct: Bool = false) {
        if case .original = format, item.type == .file, item.fileURLs.count > 1 {
            paste([item], into: targetApp, monitor: monitor, direct: direct)
            return
        }
        pasteSingle(item, into: targetApp, monitor: monitor, format: format, direct: direct)
    }

    private static func pasteSingle(_ item: ClipItem, into targetApp: NSRunningApplication?,
                                    monitor: ClipboardMonitor, format: PasteFormat = .original, direct: Bool) {
        sequenceGeneration &+= 1
        let previous = NSPasteboard.general.changeCount
        let change = copy(item, format: format)
        guard previous != change else { NSSound.beep(); return }
        monitor.suppressUntilChangeCount = change
        guard let target = targetApp, !target.isTerminated else {
            AppController.shared.confirmCopy()
            return
        }
        target.activate()
        #if MAS
        AppController.shared.confirmCopy()
        #else
        guard direct || Settings.shared.pasteDirectly else {
            AppController.shared.confirmCopy()
            return
        }
        guard canSendPaste else {
            AppController.shared.noteBlockedDirectPaste()
            return
        }
        let generation = sequenceGeneration
        waitForFrontmost(target, attempts: 20) {
            guard sequenceGeneration == generation, NSPasteboard.general.changeCount == change else { return }
            sendCommandV(to: target)
            if Settings.shared.playSound { ClipSound.paste.play() }
        }
        #endif
    }

    /// Pastes the steps of a multi-clip selection (see `ClipComposer`) in
    /// order. One step is an ordinary paste. Several are written and pasted
    /// one at a time, which is the only delivery every app understands for
    /// text next to images.
    static func paste(_ original: [ClipItem],
                      into targetApp: NSRunningApplication?,
                      monitor: ClipboardMonitor, direct: Bool = false) {
        let enabled = (direct || Settings.shared.pasteDirectly) && canSendPaste && targetApp?.isTerminated == false
        let steps = MediaBatch.delivery(original, to: targetApp?.bundleIdentifier, direct: enabled)
        guard steps.count > 1 else {
            if let only = steps.first { pasteSingle(only, into: targetApp, monitor: monitor, direct: direct) }
            return
        }
        sequenceGeneration &+= 1

        #if !MAS
        if direct || Settings.shared.pasteDirectly, canSendPaste,
           let target = targetApp, !target.isTerminated {
            target.activate()
            let isBatch = MediaBatch.urls(original) != nil
                && (MediaBatch.isChat(target.bundleIdentifier) || target.bundleIdentifier?.lowercased() == "com.microsoft.word")
            pasteNext(of: steps[...], into: target, monitor: monitor, generation: sequenceGeneration,
                      original: isBatch ? original : nil)
            return
        }
        #endif

        // Without a way to press Command-V between clips, the selection goes
        // out as one multi-item pasteboard for the user to paste.
        let previous = NSPasteboard.general.changeCount
        let change = copy(steps)
        guard change != previous else { NSSound.beep(); return }
        monitor.suppressUntilChangeCount = change
        targetApp?.activate()
        if (direct || Settings.shared.pasteDirectly), targetApp != nil, !canSendPaste {
            AppController.shared.noteBlockedDirectPaste()
        } else {
            AppController.shared.confirmCopy(count: steps.count)
        }
    }

    #if !MAS
    private static func pasteNext(of steps: ArraySlice<ClipItem>,
                                  into app: NSRunningApplication,
                                  monitor: ClipboardMonitor,
                                  generation: Int, original: [ClipItem]?) {
        guard generation == sequenceGeneration, !app.isTerminated,
              let step = steps.first else { return }
        let rest = steps.dropFirst()
        let previousChange = NSPasteboard.general.changeCount
        let change = (original == nil ? nil : MediaBatch.writeAttachment(step, to: .general)) ?? copy(step)
        monitor.suppressUntilChangeCount = change
        // A step that wrote nothing (its image file is gone) must not send
        // Command-V: the previous clip is still on the pasteboard and would
        // be pasted a second time.
        guard change != previousChange else {
            if original != nil { NSSound.beep(); return }
            pasteNext(of: rest, into: app, monitor: monitor, generation: generation, original: original)
            return
        }
        // Checked before every step, not just the first: if the user has
        // moved to another app, the rest of the selection stays unpasted
        // instead of landing there.
        waitForFrontmost(app, attempts: 20) {
            guard generation == sequenceGeneration, NSPasteboard.general.changeCount == change else { return }
            sendCommandV(to: app)
            if rest.isEmpty && Settings.shared.playSound { ClipSound.paste.play() }
            guard !rest.isEmpty || original != nil else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + (original == nil ? sequenceInterval : 0.65)) {
                guard sequenceGeneration == generation, NSPasteboard.general.changeCount == change,
                      app.isActive, !app.isTerminated,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
                      !(NSApp.keyWindow is BarPanel) else { return }
                if rest.isEmpty, let original {
                    monitor.suppressUntilChangeCount = copy(MediaBatch.delivery(original, to: app.bundleIdentifier, direct: false))
                    return
                }
                pasteNext(of: rest, into: app, monitor: monitor, generation: generation, original: original)
            }
        }
    }

    private static func waitForFrontmost(_ app: NSRunningApplication,
                                         attempts: Int,
                                         then paste: @escaping @MainActor () -> Void) {
        guard attempts > 0, !app.isTerminated else { return }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier {
            // A nonactivating panel may have stolen keyboard focus while the
            // destination remained frontmost. Allow it to regain key focus first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.055) {
                guard !app.isTerminated, NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
                      !(NSApp.keyWindow is BarPanel) else { return }
                paste()
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
            waitForFrontmost(app, attempts: attempts - 1, then: paste)
        }
    }

    private static func sendCommandV(to target: NSRunningApplication) {
        let src = CGEventSource(stateID: .privateState)
        let v = CGKeyCode(kVK_ANSI_V)
        guard let down = CGEvent(keyboardEventSource: src, virtualKey: v, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: v, keyDown: false) else { return }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.postToPid(target.processIdentifier)
        up.postToPid(target.processIdentifier)
    }

    @discardableResult
    static func ensureAccessibility(prompt: Bool) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let opts = [key: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(opts)
    }
    #endif
}
