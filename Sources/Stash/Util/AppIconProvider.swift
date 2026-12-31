import AppKit

@MainActor
enum AppIconProvider {
    private static var cache: [String: NSImage] = [:]

    private static var locations = [String:URL]()
    static func refresh(_ apps:[String:URL]) {
        locations = apps
        cache.removeAll(keepingCapacity:true)
    }

    static let application: NSImage = {
        if let url = Bundle.main.url(forResource: "Sixtwo Stash", withExtension: "icns"),
           let icon = NSImage(contentsOf: url) {
            return icon
        }
        return NSApp.applicationIconImage ?? generic
    }()

    static func icon(forBundleID bundleID: String?) -> NSImage {
        guard let bundleID else { return generic }
        if bundleID == Bundle.main.bundleIdentifier { return application }
        if let cached = cache[bundleID] { return cached }
        var image = generic
        if let url = SourceDirectory.sixtwo(bundleID) ?? locations[bundleID] ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            image = NSWorkspace.shared.icon(forFile: url.path)
        }
        cache[bundleID] = image
        return image
    }

    static let generic: NSImage =
        NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)
        ?? NSImage()
}
