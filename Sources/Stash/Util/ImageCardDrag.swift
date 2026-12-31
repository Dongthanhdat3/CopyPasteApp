import AppKit
import ImageIO

// One drag item, with a real file for web upload controls and PNG bytes for
// native editors. Never give a drop target a path into the history store.
@MainActor final class ImageCardDrag: NSObject, NSDraggingSource {
    static let shared = ImageCardDrag()
    private weak var panel: BarPanel?
    private var token = 0
    private var export: URL?

    static func payload(_ source: URL) throws -> (NSPasteboardItem, URL) {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent("Sixtwo-Stash-Drags", isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // Also expire abandoned exports after an app restart.
        let old = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey])
        for file in old ?? [] where file.pathExtension == "png" && UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil {
            if let created = try? file.resourceValues(forKeys: [.creationDateKey]).creationDate,
               created.timeIntervalSinceNow < -3600 { try? fm.removeItem(at: file) }
        }
        let file = directory.appendingPathComponent(UUID().uuidString + ".png")
        try fm.copyItem(at: source, to: file)
        do {
            let data = try Data(contentsOf: file, options: .mappedIfSafe)
            let item = NSPasteboardItem()
            guard item.setString(file.absoluteString, forType: .fileURL),
                  item.setData(data, forType: .png) else { throw CocoaError(.fileWriteUnknown) }
            return (item, file)
        } catch {
            try? fm.removeItem(at: file)
            throw error
        }
    }

    func begin(_ clip: ClipItem, panel: BarPanel, view: NSView, event: NSEvent) -> Bool {
        guard export == nil, clip.type == .image, event.type == .leftMouseDragged,
              let url = ClipboardStore.shared.imageURL(for: clip),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 320] as CFDictionary),
              let (writer, file) = try? Self.payload(url) else { return false }
        self.panel = panel
        token = ClipboardStore.shared.barPresentationToken
        export = file
        let pt = view.convert(event.locationInWindow, from: nil)
        let scale = 160 / CGFloat(max(image.width, image.height))
        let w = CGFloat(image.width) * scale, h = CGFloat(image.height) * scale
        let item = NSDraggingItem(pasteboardWriter: writer)
        item.setDraggingFrame(NSRect(x:pt.x-w/2,y:pt.y-h/2,width:w,height:h), contents: NSImage(cgImage:image,size:NSSize(width:w,height:h)))
        let session = view.beginDraggingSession(with:[item], event:event, source:self)
        session.animatesToStartingPositionsOnCancelOrFail = false
        return true
    }

    func draggingSession(_ session:NSDraggingSession, sourceOperationMaskFor context:NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }
    func draggingSession(_ session:NSDraggingSession, willBeginAt screenPoint:NSPoint) {
        // Let a destination under the bar receive the drop.
        panel?.ignoresMouseEvents = true
        panel?.alphaValue = 0
    }
    func draggingSession(_ session:NSDraggingSession, endedAt screenPoint:NSPoint, operation:NSDragOperation) {
        if let file = export {
            // Web upload controls can open the file asynchronously after drop.
            DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now() + (operation.isEmpty ? 0 : 3600)) {
                try? FileManager.default.removeItem(at:file)
            }
        }
        export = nil
        defer { panel = nil }
        guard let panel, token == ClipboardStore.shared.barPresentationToken else { return }
        panel.alphaValue = 1
        panel.ignoresMouseEvents = false
        if !operation.isEmpty { AppController.shared.hideBar() }
    }
}
