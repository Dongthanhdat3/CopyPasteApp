import AppKit

// Compile with AppController.swift and Sources/Pesty/*/*.swift in place of Main.swift.
// No system clipboard writes. Each sample uses its own isolated pasteboard.
@main struct ClipboardRecognition {
  @MainActor static func main() {
    let word = "Transitions"
    let rtf = Data(#"{\rtf1\ansi\b Transitions}"#.utf8)
    let preview = NSImage(systemSymbolName: "star", accessibilityDescription: nil)!.tiffRepresentation!
    let ppt = "com.microsoft.Powerpoint"
    let browser = "com.brave.Browser"
    let marker = NSPasteboard.PasteboardType("com.microsoft.Art--Text-ClipFormat")
    typealias Format = NSPasteboard.PasteboardType
    @MainActor func check(_ app: String, _ expected: ClipType, _ text: String?,
                          _ data: [Format: Data], paste: String? = nil) {
      let input = NSPasteboard.withUniqueName()
      let output = NSPasteboard.withUniqueName()
      defer { input.releaseGlobally(); output.releaseGlobally() }
      input.setString(app, forType: .init("org.nspasteboard.source"))
      input.setData(preview, forType: .tiff)
      if let text { input.setString(text, forType: .string) }
      for (format, bytes) in data { input.setData(bytes, forType: format) }
      guard let clip = ClipboardMonitor(pasteboard: input).makeItem() else { fatalError(app) }
      defer {
        if let file = ClipboardStore.shared.imageURL(for: clip) { try? FileManager.default.removeItem(at: file) }
      }
      precondition(clip.type == expected, "\(app) expected \(expected), got \(clip.type)")
      if let paste {
        PasteService.copy(clip, to: output)
        precondition(output.string(forType: .string) == paste, app)
        precondition(output.data(forType: .tiff) == nil && output.data(forType: .png) == nil)
        if expected == .richText { precondition(output.data(forType: .rtf) == rtf) }
      }
      print(app, expected, "OK")
    }
    check(ppt, .richText, word, [marker: Data([1]), .rtf: rtf, .html: Data("<b>Transitions</b>".utf8)], paste: word)
    check(browser, .text, word, [marker: Data([1])], paste: word)
    check(ppt, .text, "Tiếng Việt", [:], paste: "Tiếng Việt")
    check("com.microsoft.Word", .richText, nil, [.rtf: rtf], paste: word)
    check("com.apple.iWork.Keynote", .richText, word, [.rtf: rtf], paste: word)
    check("com.microsoft.Excel", .table, "A\tB", [.tabularText: Data("A\tB".utf8)], paste: "A\tB")
    check(ppt, .image, nil, [:])
    check(ppt, .image, "\u{fffc}", [:])
    check(browser, .image, "https://example.org/a.png", [.html: Data("<img src='a.png'>".utf8)])
    check(browser, .link, "https://example.org/", [.URL: Data("https://example.org/".utf8)], paste: "https://example.org/")
    check("com.apple.finder", .file, nil, [.fileURL: Data("file:///tmp/sample.png".utf8)])
  }
}
