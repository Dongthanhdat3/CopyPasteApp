// Regression coverage for Office text, embedded pictures and file batches.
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
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally(); try? FileManager.default.removeItem(at: root) }
    let pictures = (1...5).map { n -> URL in
      let url = root.appendingPathComponent("Ảnh \(n).png")
      let pixel = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 65 + n, pixelsHigh: 55,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
      let color: [UInt8] = [UInt8(35 * n), UInt8(255 - 35 * n), 150, 255]
      for y in 0..<55 {
        let row = pixel.bitmapData!.advanced(by: y * pixel.bytesPerRow)
        for x in 0..<pixel.pixelsWide {
          for channel in 0..<4 { row[4 * x + channel] = color[channel] }
        }
      }
      try! pixel.representation(using: .png, properties: [:])!.write(to: url)
      return url
    }
    let monitor = ClipboardMonitor(pasteboard: board)
    for name in ["org.blenderfoundation.blender", "com.wondershare.filmoramacos"] {
      board.clearContents()
      board.setString(name, forType: .init("org.nspasteboard.source"))
      board.setString("CP sample", forType: .string)
      let value = monitor.makeItem()
      precondition(value?.text == "CP sample" && value?.sourceBundleID == name)
      print("text capture", name, "OK")
    }
    func files(_ urls: [URL]) -> ClipItem { ClipItem(type: .file, fileURLs: urls.map(\.absoluteString)) }
    func roundtrip(_ urls: [URL]) {
      let original = files(urls)
      PasteService.copy(original, to: board)
      precondition(board.pasteboardItems?.count == urls.count)
      let captured = monitor.makeItem()
      precondition(captured?.fileURLs == original.fileURLs)
      precondition(MediaBatch.delivery([original], to: "com.apple.finder", direct: true) == [original])
      let steps = MediaBatch.delivery([original], to: "com.openai.codex", direct: true)
      precondition(steps.map(\.fileURLs) == urls.map { [$0.absoluteString] })
      let grouped = MediaBatch.delivery(steps, to: "com.openai.codex", direct: false)
      precondition(grouped.count == 1 && grouped[0].fileURLs == original.fileURLs)
      print("batch", urls.count, "URL items and Codex order OK")
    }
    roundtrip(pictures)
    let other = ["a.mov","b.mp4","c.pdf","d.blend","e.wfp"].map { root.appendingPathComponent($0) }
    for (index, file) in other.enumerated() {
      try! Data([UInt8(index)]).write(to: file)
    }
    roundtrip(other)
    roundtrip(pictures + other)
    let composed = ClipComposer.steps(for: pictures.map { files([$0]) })
    precondition(composed.count == 1 && composed[0].fileURLs == pictures.map(\.absoluteString))
    let wordInput = MediaBatch.delivery(composed, to: "com.microsoft.Word", direct: true)
    let payload = String(decoding: wordInput[0].rtfData!, as: UTF8.self)
    precondition(wordInput.count == 1 && payload.components(separatedBy: "\\pict\\pngblip").count == 6)
    precondition(!payload.contains(root.path))
    let chunks = payload.components(separatedBy: "\\pict\\pngblip").dropFirst()
    for (i, chunk) in chunks.enumerated() { precondition(chunk.hasPrefix("\\picw\(66+i)\\pich55")) }
    for (chunk, picture) in zip(chunks, pictures) {
      let encoded = chunk.drop(while: { $0 != "\n" }).prefix(while: { $0 != "}" }).filter { !$0.isWhitespace }
      let expected = try! Data(contentsOf: picture).map { String(format: "%02x", $0) }.joined()
      precondition(encoded == expected)
    }
    print("Word: 5 inline pictures in one ordered RTF OK")
    let cards = pictures.map { url -> ClipItem in
      var card = ClipItem(type: .image)
      card.imageFileName = ClipboardStore.shared.storeImageData(try! Data(contentsOf: url))!
      return card
    }
    defer {
      for card in cards {
        if let url = ClipboardStore.shared.imageURL(for: card) { try? FileManager.default.removeItem(at: url) }
      }
    }
    let selection = ClipComposer.steps(for: cards)
    precondition(selection.count == 5)
    for direct in [true, false] {
      let fragment = MediaBatch.delivery(selection, to: "com.microsoft.Word", direct: direct)
      precondition(fragment.count == 1 && fragment[0].rtfData == wordInput[0].rtfData)
    }
    let movieGroup = ClipItem(type: .file, text: "a.mov, b.mp4", fileURLs: Array(other.prefix(2)).map(\.absoluteString))
    let movies = MediaBatch.delivery([movieGroup], to: ppt, direct: true)
    precondition(movies.count == 1 && movies[0].fileURLs == movieGroup.fileURLs)
    PasteService.copy(movies, to: board)
    precondition(board.pasteboardItems?.count == 2 && board.string(forType: .string) == nil)
    let codex = MediaBatch.delivery(selection, to: "com.openai.codex", direct: true)
    precondition(codex.count == 5)
    print("5 separate image cards, Word keyboard and direct paste, 2 movies without filenames OK")
    for (i, step) in codex.enumerated() {
      let changed = MediaBatch.writeAttachment(step, to: board)
      let data = try! Data(contentsOf: pictures[i])
      precondition(changed != nil && board.data(forType: .png) == data && board.string(forType: .string) == nil)
    }
    board.clearContents()
    let writers = pictures.map { url -> NSPasteboardItem in
      let writer = NSPasteboardItem()
      writer.setData(try! Data(contentsOf: url), forType: .png)
      return writer
    }
    precondition(board.writeObjects(writers))
    let group = monitor.makeItem()!
    precondition(group.type == .file && group.fileURLs.count == 5)
    for (path, url) in zip(group.fileURLs,pictures) {
      let bytes = try! Data(contentsOf: url)
      precondition((try? Data(contentsOf: URL(string: path)!)) == bytes)
    }
    FinderMedia.discard(group.mediaID!)
    board.clearContents()
    board.setPropertyList(other.map(\.path), forType: .init("NSFilenamesPboardType"))
    precondition(monitor.makeItem()?.fileURLs == other.map(\.absoluteString))
    board.clearContents()
    let hidden = NSPasteboardItem()
    hidden.setString("1", forType: .init("org.nspasteboard.ConcealedType"))
    hidden.setString("hidden", forType: .string)
    precondition(board.writeObjects(["test" as NSString,hidden]))
    precondition(monitor.makeItem() == nil)
    print("five bitmaps, legacy paths, mixed concealed group OK")
  }
}
