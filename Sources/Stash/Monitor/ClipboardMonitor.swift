import AppKit
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

@MainActor
final class ClipboardMonitor {
  private static let sourceType = NSPasteboard.PasteboardType("org.nspasteboard.source")
  private static let htmlCaptureLimit = 640 * 1024
  private let pasteboard: NSPasteboard
  private var lastChangeCount: Int
  private var timer: Timer?
  private var fetching = false
  var onCapture: (() -> Void)?

  var suppressUntilChangeCount: Int = -1
  private(set) var isPaused = false

  init(pasteboard: NSPasteboard = .general) {
    self.pasteboard = pasteboard
    lastChangeCount = pasteboard.changeCount
  }

  func start() {
    timer?.invalidate()
    let t = Timer(timeInterval: 0.18, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.poll() }
    }
    RunLoop.main.add(t, forMode: .common)
    timer = t
  }

  func stop() {
    timer?.invalidate()
    timer = nil
  }

  func finishCaptures() -> Task<Void, Never>? {
    stop()
    return pending
  }

  func togglePause() { isPaused.toggle() }

  private var tryingRevision = -1
  private var attempts = 0
  private var pending: Task<Void, Never>?
  private var sequence = 0
  private enum Capture {
    case ready(ClipItem)
    case bitmap(ClipItem, Data)
    case pictures(ClipItem, [Data])
    case media(ClipItem)
    case retry, ignored
  }

  func poll() {
    guard !fetching else { return }
    let current = pasteboard.changeCount
    guard current != lastChangeCount else { return }
    guard !isPaused, current != suppressUntilChangeCount else {
      lastChangeCount = current
      return
    }
    if tryingRevision != current {
      tryingRevision = current
      attempts = 0
    }
    fetching = true
    defer { fetching = false }
    let result = read(allowFallback: attempts >= 6)
    guard current == pasteboard.changeCount, !isPaused else { return }
    if case .retry = result, attempts < 6 {
      attempts += 1
      return
    }
    lastChangeCount = current
    switch result {
    case .ready(let clip) where pending == nil: commit(clip)
    case .ready, .bitmap, .pictures, .media:
      // Serialize just the commits behind a slow image so a later copy stays on top.
      let previous = pending
      let generation = ClipboardStore.shared.captureGeneration
      sequence &+= 1
      let ticket = sequence
      pending = Task { [weak self] in
        await previous?.value
        guard let self else { return }
        defer { if sequence == ticket { pending = nil } }
        guard generation == ClipboardStore.shared.captureGeneration else { return }
        switch result {
        case .ready(let clip): commit(clip)
        case .pictures(let clip, let pictures):
          let saved = await Task.detached(priority: .userInitiated) {
            Self.savePictures(clip, pictures)
          }.value
          if let saved, generation == ClipboardStore.shared.captureGeneration {
            commit(saved)
          } else if let id = saved?.mediaID {
            FinderMedia.discard(id)
          }
        case .media(let clip):
          let saved = await Task.detached(priority: .userInitiated) {
            FinderMedia.capture(clip)
          }.value
          if generation == ClipboardStore.shared.captureGeneration {
            commit(saved)
          } else if let id = saved.mediaID {
            await Task.detached(priority: .utility) { FinderMedia.discard(id) }.value
          }
        case .bitmap(let clip, let bytes):
          let directory = ClipboardStore.shared.captureDirectory
          let item = await Task.detached(priority: .userInitiated) {
            Self.persist(clip, bytes, directory)
          }.value
          if let item {
            if generation == ClipboardStore.shared.captureGeneration, directory == ClipboardStore.shared.captureDirectory {
              commit(item)
            } else if let name = item.imageFileName {
              try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
            }
          } else if generation == ClipboardStore.shared.captureGeneration, lastChangeCount == current, attempts < 6 {
            attempts += 1
            lastChangeCount = -1
          }
        default: break
        }
      }
    case .ignored, .retry: break
    }
  }

  private func commit(_ item: ClipItem) {
    ClipboardStore.shared.addCaptured(item)
    BrowserSubject.enrich(item)
    onCapture?()
  }

  func makeItem() -> ClipItem? {
    switch read(allowFallback: true) {
    case .ready(let clip), .media(let clip): return clip
    case .pictures(let clip, let pictures): return Self.savePictures(clip, pictures)
    case .bitmap(let clip, let bytes):
      return Self.persist(clip, bytes, ClipboardStore.shared.captureDirectory)
    default: return nil
    }
  }

  private func read(allowFallback: Bool) -> Capture {
    let types = pasteboard.types ?? []

    if types.contains(NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")) {
      return .ignored
    }
    if UserDefaults.standard.object(forKey: "ignoreTransient") as? Bool != false,
      types.contains(NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
    {
      return .ignored
    }
    if Settings.shared.ignoreConcealed,
      types.contains(NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType"))
    {
      return .ignored
    }

    let declaredSourceID = Self.validatedSourceBundleID(pasteboard.string(forType: Self.sourceType))
    let front = NSWorkspace.shared.frontmostApplication
    let src: NSRunningApplication?
    if front == nil || front?.bundleIdentifier == Bundle.main.bundleIdentifier {
      src = AppController.shared.lastActiveApp
    } else {
      src = front
    }
    let bundleID: String?
    let appName: String?
    if types.contains(NSPasteboard.PasteboardType("com.apple.is-remote-clipboard")) {
      guard UserDefaults.standard.object(forKey: "allowHandoff") as? Bool != false else {
        return .ignored
      }
      bundleID = SourceDirectory.phone
      appName = "Phản chiếu iPhone"
    } else if let declaredSourceID {
      bundleID = declaredSourceID
      appName = applicationName(forBundleID: declaredSourceID)
    } else {
      bundleID = src?.bundleIdentifier
      appName = src?.localizedName
    }

    // The pasteboard is polled every 0.18s, so by the time a copy is noticed the user
    // may already have switched away from the app they copied from. Check the app
    // that was frontmost a moment ago as well: a false positive costs one skipped
    // clip, a false negative leaks a password into history and into iCloud.
    let ignored =
      Settings.shared.isIgnoringSourceApp(bundleID)
      || Settings.shared.isIgnoringSourceApp(declaredSourceID)
      || Settings.shared.isIgnoringSourceApp(src?.bundleIdentifier)
      || Settings.shared.isIgnoringSourceApp(AppController.shared.lastActiveApp?.bundleIdentifier)
    guard !ignored else { return .ignored }

    func decorate(_ item: inout ClipItem) {
      item.sourceBundleID = bundleID
      item.sourceAppName = appName
    }

    let entries = pasteboard.pasteboardItems ?? []
    if entries.count > 1 && entries.contains(where: { entry in
      entry.types.contains { type in
        type.rawValue == "org.nspasteboard.ConcealedType"
        || (type.rawValue == "org.nspasteboard.TransientType" && UserDefaults.standard.object(forKey: "ignoreTransient") as? Bool != false)
        || (type.rawValue == "org.nspasteboard.AutoGeneratedType" && Settings.shared.ignoreConcealed)
      }
    }) { return .ignored }
    var urls = pasteboard.readObjects(
      forClasses: [NSURL.self],
      options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    // Some Qt and older AppKit apps only publish a single filename array.
    if urls.count <= 1, let names = pasteboard.propertyList(forType: .init("NSFilenamesPboardType")) as? [String],
       names.count > 1, names.allSatisfy({ $0.hasPrefix("/") && !$0.contains("\0") }) {
      let legacy = names.map { URL(fileURLWithPath: $0) }
      if urls.isEmpty || legacy.first?.path == urls.first?.path { urls = legacy }
    }
    if !urls.isEmpty {
      var item = ClipItem(
        type: .file,
        text: urls.map(\.lastPathComponent).joined(separator: ", "),
        fileURLs: urls.map(\.absoluteString))
      decorate(&item)
      if bundleID == "com.apple.finder", src?.bundleIdentifier == bundleID,
        UserDefaults.standard.object(forKey: "saveFinderMedia") as? Bool != false,
        urls.prefix(100).contains(where: FinderMedia.supports) {
        return .media(item)
      }
      return .ready(item)
    }

    let tabular = types.contains(.tabularText) ? pasteboard.string(forType: .tabularText) : nil
    let rawText = pasteboard.string(forType: .string) ?? tabular
    let plainURL = pasteboard.string(forType: .URL)
    let explicitURL =
      plainURL.map {
        isLink($0)
          && (rawText == nil || rawText?.trimmingCharacters(in: .whitespacesAndNewlines) == $0)
      } ?? false
    let imageTypes = Self.imageTypes(types)
    let markup = types.contains(.html) ? pasteboard.data(forType: .html) : nil
    let rich = types.contains(.rtf) ? pasteboard.data(forType: .rtf) : nil
    // Large browser image data URLs need no DOM traversal.
    let inspectHTML = (markup?.count ?? 0) <= Self.htmlCaptureLimit || TableClip.tableMarkup(markup)
    let htmlSelection = inspectHTML ? SelectionContent.html(markup) : nil
    let grid = htmlSelection?.cells == true ? htmlSelection : SelectionContent.rtf(rich)
    let tabbed = rawText.map { TableClip.looksTabular($0, from: bundleID) } ?? false
    // Some producers supply only the cells as TSV alongside a complete text selection.
    let extraText: Bool
    if let tabular, !tabular.isEmpty, let rawText, let range = rawText.range(of: tabular) {
      extraText = !(String(rawText[..<range.lowerBound]) + rawText[range.upperBound...])
        .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    } else { extraText = false }
    let mixed = (grid?.cells == true && grid?.prose == true) || (extraText && !tabbed)
    if !mixed && (grid?.cells == true || tabbed || tabular != nil) {
      var cells = tabular ?? rawText
      if cells?.isEmpty != false || (tabular == nil && rawText?.contains("\t") != true && htmlSelection?.cells == true) {
        cells = grid?.text ?? cells
      }
      if let cells, !cells.isEmpty || grid?.cells == true {
        var clip = ClipItem(type: .table, text: cells, rtfData: rich, htmlData: markup)
        decorate(&clip)
        return .ready(clip)
      }
      if !allowFallback { return .retry }
    }

    // Copy Image in a browser can include its URL and an <img> fragment.
    // A shared location or a titled page with attached artwork remains a link.
    let imgTag =
      markup.map {
        String(decoding: $0.prefix(4096), as: UTF8.self).localizedCaseInsensitiveContains("<img")
      } ?? false
    let imageURL =
      plainURL.flatMap(URL.init(string:)).flatMap { UTType(filenameExtension: $0.pathExtension) }?
      .conforms(to: .image) == true
    let sharedPage = !mixed && explicitURL && !(imgTag || imageURL)
    // Office publishes a TIFF preview alongside selected text. Prefer editable
    // content from the same copy, even if the user has already switched apps.
    var selection = rawText
    var selectionRTF: Data?
    if mixed, rawText?.isEmpty != false || rawText == tabular { selection = grid?.text }
    var preferText = mixed
    if !mixed, !sharedPage, !imageTypes.isEmpty {
      let officeText = types.contains(.init("com.microsoft.Art--Text-ClipFormat"))
      let editor = ["com.microsoft.powerpoint", "com.microsoft.word", "com.apple.iwork.keynote",
                    "com.apple.iwork.pages"].contains(bundleID?.lowercased() ?? "")
      if officeText || (!imgTag && !imageURL && (editor || types.contains(.rtf))) {
        let ignored = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
          .union(CharacterSet(charactersIn: "\u{fffc}\u{200b}\u{feff}"))
        func hasText(_ string: String?) -> Bool {
          string?.rangeOfCharacter(from: ignored.inverted) != nil
        }
        if !hasText(selection), types.contains(.rtf),
          let data = rich ?? pasteboard.data(forType: .rtf), data.count <= Self.htmlCaptureLimit,
          let text = NSAttributedString(rtf: data, documentAttributes: nil)?.string,
          hasText(text) {
          selection = text
          selectionRTF = data
        }
        preferText = hasText(selection)
      }
    }
    if imageTypes.isEmpty, !sharedPage, rawText?.isEmpty != false, imgTag,
      let markup, let bytes = Self.embeddedImage(markup)
    {
      var item = ClipItem(type: .image)
      decorate(&item)
      return .bitmap(item, bytes)
    }
    if !sharedPage, !preferText, !imageTypes.isEmpty {
      if entries.count > 1, entries.count <= 100,
        entries.allSatisfy({ !Self.imageTypes($0.types).isEmpty }) {
        var pictures: [Data] = []
        var budget = 128 * 1024 * 1024
        for entry in entries {
          guard let bytes = Self.imageTypes(entry.types).lazy.compactMap({ entry.data(forType: $0) }).first,
            !bytes.isEmpty, bytes.count <= budget else { return .retry }
          pictures.append(bytes)
          budget -= bytes.count
        }
        var group = ClipItem(type: .file)
        decorate(&group)
        return .pictures(group, pictures)
      }
      for type in imageTypes {
        guard let data = pasteboard.data(forType: type), !data.isEmpty,
          let source = CGImageSourceCreateWithData(data as CFData, nil),
          CGImageSourceGetCount(source) > 0,
          CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
        else { continue }
        var item = ClipItem(type: .image)
        decorate(&item)
        return .bitmap(item, data)
      }
      if !allowFallback { return .retry }
    }

    let rtf = selectionRTF ?? rich ?? pasteboard.data(forType: .rtf)
    var html = markup
    if !mixed, let data = html, data.count > Self.htmlCaptureLimit { html = nil }
    var value = selection ?? plainURL
    if value == nil, let rtf {
      value = NSAttributedString(rtf: rtf, documentAttributes: nil)?.string
    }
    if value == nil { value = htmlSelection?.text }
    if let string = value, !string.isEmpty {
      let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
      let type: ClipType
      if mixed {
        type = .richText
      } else if isLink(trimmed) {
        type = .link
      } else if rtf != nil || htmlSelection?.styled == true {
        type = .richText
      } else {
        type = .text
      }
      var item = ClipItem(type: type, text: string, rtfData: rtf, htmlData: html)
      if type != .link {
        // Chromium and WebKit may attach the source of a copied selection.
        // Store only a known service name, never the conversation URL.
        let sourceType = NSPasteboard.PasteboardType("org.chromium.source-url")
        let origin = types.contains(sourceType) ? pasteboard.string(forType: sourceType) : plainURL
        if let origin, origin.utf8.count < 16384, let info = LinkIdentity(origin) {
          switch info.kind {
          case .mail: item.messageSource = "mail"
          case .chat: item.messageSource = info.brand
          default: break
          }
        }
      }
      if type == .link {
        item.copiedPageTitle = LinkTitle.copied(pasteboard, address: trimmed, html: html)
        if explicitURL, let url = LinkIdentity.address(trimmed),
          let format = imageTypes.first,
          let data = pasteboard.data(forType: format)
        {
          ClipboardArtwork.accept(data, for: url)
        }
      }
      decorate(&item)
      return .ready(item)
    }

    if hasColorType(types), let color = NSColor(from: pasteboard) {
      var item = ClipItem(type: .color, colorHex: color.usingColorSpace(.sRGB)?.hexString)
      decorate(&item)
      return .ready(item)
    }

    return .retry
  }

  private func hasColorType(_ types: [NSPasteboard.PasteboardType]) -> Bool {
    types.contains { $0.rawValue.localizedCaseInsensitiveContains("color") }
  }

  // Some providers put the only bitmap in an HTML data URI. Never fetch
  // remote image URLs from a copied selection.
  private static func embeddedImage(_ markup: Data) -> Data? {
    guard markup.count <= 80 * 1024 * 1024, let html = String(data: markup, encoding: .utf8),
      let start = html.range(
        of:
          #"<img\b[^>]{0,2048}?\bsrc\s*=\s*["']data:image/(?:png|gif|jpe?g|webp|heic|avif);base64,"#,
        options: [.regularExpression, .caseInsensitive]),
      let end = html[start.upperBound...].firstIndex(where: { $0 == "'" || $0 == "\"" }),
      let data = Data(base64Encoded: String(html[start.upperBound..<end])),
      CGImageSourceCreateWithData(data as CFData, nil) != nil
    else { return nil }
    return data
  }

  private static func imageTypes(_ types: [NSPasteboard.PasteboardType]) -> [NSPasteboard
    .PasteboardType]
  {
    let standard: [NSPasteboard.PasteboardType] = [.png, .tiff]
    return standard.filter(types.contains)
      + types.filter { type in
        guard !standard.contains(type) else { return false }
        return UTType(type.rawValue)?.conforms(to: .image) == true
          || ["image/png", "image/jpeg", "image/webp", "image/gif", "image/avif", "image/heic"]
            .contains(type.rawValue)
      }
  }

  // Keep an all-bitmap copy as a single file card. Reuse the existing
  // history/undo lifetime for its private files, including failed captures.
  nonisolated private static func savePictures(_ clip: ClipItem, _ images: [Data]) -> ClipItem? {
    var result = clip
    let id = UUID()
    let folder = FinderMedia.root.appendingPathComponent(id.uuidString, isDirectory: true)
    guard folder.standardizedFileURL.path == folder.resolvingSymlinksInPath().path else { return nil }
    var complete = false
    defer { if !complete { FinderMedia.discard(id) } }
    for (i, bytes) in images.enumerated() {
      guard !Task.isCancelled, let name = persist(ClipItem(type: .image), bytes, folder)?.imageFileName else { return nil }
      let url = folder.appendingPathComponent("Sixtwo Stash-\(i + 1).png")
      do { try FileManager.default.moveItem(at: folder.appendingPathComponent(name), to: url) }
      catch { return nil }
      result.fileURLs.append(url.absoluteString)
    }
    result.text = result.fileURLs.compactMap { URL(string: $0)?.lastPathComponent }.joined(separator: ", ")
    result.mediaID = id
    complete = true
    return result
  }

  nonisolated private static func persist(_ clip: ClipItem, _ bytes: Data, _ directory: URL)
    -> ClipItem?
  {
    autoreleasepool {
      guard let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { return nil }
      let data: Data
      if CGImageSourceGetType(source) as String? == UTType.png.identifier {
        data = bytes
      } else {
        let converted = NSMutableData()
        guard
          let target = CGImageDestinationCreateWithData(
            converted, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImageFromSource(target, source, 0, nil)
        guard CGImageDestinationFinalize(target) else { return nil }
        data = converted as Data
      }
      var result = clip
      result.imageHash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
      guard let name = ClipboardStore.writeImage(data, to: directory) else { return nil }
      result.imageFileName = name
      return result
    }
  }

  private static func validatedSourceBundleID(_ raw: String?) -> String? {
    guard let raw, !raw.isEmpty, raw.count <= 255, raw.contains(".") else { return nil }
    let allowed = CharacterSet(
      charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.-")
    guard raw.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
    return raw
  }

  private func applicationName(forBundleID bundleID: String) -> String? {
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
      let bundle = Bundle(url: url)
    else { return nil }
    return (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
      ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
  }

  private func isLink(_ s: String) -> Bool {
    LinkIdentity.address(s) != nil
  }
}

extension NSColor {
  fileprivate convenience init?(from pasteboard: NSPasteboard) {
    guard let objs = pasteboard.readObjects(forClasses: [NSColor.self], options: nil) as? [NSColor],
      let c = objs.first
    else { return nil }
    self.init(cgColor: c.cgColor)
  }
}
