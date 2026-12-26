import AppKit
import AVFoundation
import ImageIO
import QuickLookThumbnailing
import UniformTypeIdentifiers

// Large enough for a 228 pt Retina card and tall documents without decoding
// the original photo or movie at display time.
private let maxPreviewPixels = 1024

@MainActor
enum ClipPreviewProvider {
  struct FileInfo {
    let icon: NSImage
    let isMissing: Bool
    var folder = false
    var entries = [String]()
    var size: String?
  }

  // A complete result so a returning card can recover the same layout, text
  // and artwork on the first frame, without a stat or a trip through Quick Look.
  final class Preview {
    let image: NSImage?
    let info: FileInfo?
    let dimensions: String?
    let duration: String?
    let revision: Date?
    let snippet: String?
    let sourceCode: Bool
    var checked = ProcessInfo.processInfo.systemUptime

    init(image: NSImage? = nil, info: FileInfo? = nil, dimensions: String? = nil,
         duration: String? = nil, revision: Date? = nil, snippet: String? = nil, sourceCode: Bool = false) {
      self.snippet = snippet
      self.sourceCode = sourceCode
      self.image = image
      self.info = info
      self.dimensions = dimensions
      self.duration = duration
      self.revision = revision
    }
  }

  private static let previews: NSCache<NSString, Preview> = {
    let cache = NSCache<NSString, Preview>()
    cache.countLimit = 192
    cache.totalCostLimit = 64 * 1024 * 1024
    return cache
  }()
  private static var loading: [String: Task<Preview, Never>] = [:]
  private static var waiters: [CheckedContinuation<Void, Never>] = []

  static func imageFileURL(for item: ClipItem) -> URL? {
    guard let url = singleFileURL(item),
          UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
    else { return nil }
    return url
  }

  static func showsImage(_ item: ClipItem) -> Bool {
    item.type == .image || imageFileURL(for: item) != nil
  }

  private static func singleFileURL(_ item: ClipItem) -> URL? {
    guard item.type == .file, item.fileURLs.count == 1, let raw = FinderMedia.resolved(item, preview: true).first,
          let url = URL(string: raw), url.isFileURL,
          url.host?.isEmpty != false || url.host?.lowercased() == "localhost"
    else { return nil }
    return url
  }

  private static func source(_ item: ClipItem) -> (url: URL, key: String)? {
    if item.type == .image, let url = ClipboardStore.shared.imageURL(for: item) {
      return (url, "clip|\(url.path)|\(item.imageHash ?? "")")
    }
    guard let url = singleFileURL(item) else { return nil }
    return (url, "file|\(url.path)")
  }

  static func cached(for item: ClipItem) -> Preview? {
    guard let key = source(item)?.key else { return nil }
    return previews.object(forKey: key as NSString)
  }

  static func fileInfo(for item: ClipItem) async -> FileInfo? {
    guard item.type == .file else { return nil }
    return await load(item, scale: 2)?.info
  }

  static func document(_ item: ClipItem, scale: CGFloat) async -> NSImage? {
    guard item.type == .file else { return nil }
    return await load(item, scale: scale)?.image
  }

  static func load(_ item: ClipItem, scale: CGFloat) async -> Preview? {
    guard let (url, key) = source(item) else { return nil }
    let owned = item.type == .image
    // Coalesce repeated visits. Cancelled cells in the queue never start I/O,
    // while a job already decoding can finish and populate the shared cache.
    while true {
      guard !Task.isCancelled else { return nil }
      if let pending = loading[key] { return await pending.value }
      let last = previews.object(forKey: key as NSString)
      if let last, (owned && last.image != nil)
        || ProcessInfo.processInfo.systemUptime - last.checked < 3 { return last }
      if loading.count < 3 {
        let picture = showsImage(item)
        let sandboxed = ClipboardStore.isSandboxed
        let task = Task.detached(priority: .userInitiated) {
          var input = url
          if item.mediaID != nil, !FileManager.default.isReadableFile(atPath: url.path),
             let raw = item.fileURLs.first, let original = URL(string: raw),
             FinderMedia.supports(original) { input = original }
          return await render(input, owned: owned, picture: picture, scale: scale,
                       sandboxed: sandboxed, prior: last)
        }
        loading[key] = task
        let result = await task.value
        loading[key] = nil
        result.checked = ProcessInfo.processInfo.systemUptime
        let rep = result.image?.representations.first
        let cost = (rep?.pixelsWide ?? 0) * (rep?.pixelsHigh ?? 0) * 4
        previews.setObject(result, forKey: key as NSString, cost: cost + 16384)
        let queued = waiters
        waiters.removeAll(keepingCapacity: true)
        for waiter in queued { waiter.resume() }
        return result
      }
      await withCheckedContinuation { waiters.append($0) }
    }
  }

  nonisolated private static func render(
    _ url: URL, owned: Bool, picture: Bool, scale: CGFloat, sandboxed: Bool, prior: Preview?
  ) async -> Preview {
    let ext = url.pathExtension.lowercased()
    func typeIcon() -> NSImage {
      NSWorkspace.shared.icon(for: UTType(filenameExtension: ext) ?? .data)
    }
    var status = stat()
    guard lstat(url.path, &status) == 0 else {
      let missing = errno == ENOENT && !sandboxed
      return Preview(info: FileInfo(icon: typeIcon(), isMissing: missing))
    }
    guard (status.st_mode & S_IFMT) != S_IFLNK,
          let values = try? url.resourceValues(forKeys: [
            .isDirectoryKey, .isPackageKey, .isRegularFileKey, .volumeIsLocalKey,
            .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .fileSizeKey,
            .contentModificationDateKey,
          ]), values.volumeIsLocal == true,
          values.ubiquitousItemDownloadingStatus != .notDownloaded
    else { return Preview(info: FileInfo(icon: typeIcon(), isMissing: false)) }

    let revision = values.contentModificationDate
    if let prior, let revision, prior.revision == revision,
       prior.image != nil || prior.snippet != nil || prior.info?.folder == true { return prior }
    let folder = values.isDirectory == true && values.isPackage != true
    var info: FileInfo?
    if !owned {
      let entries = folder && values.isUbiquitousItem != true ? folderSample(url) : []
      let size = folder ? nil : values.fileSize.map {
        ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file)
      }
      info = FileInfo(icon: NSWorkspace.shared.icon(forFile: url.path), isMissing: false,
                      folder: folder, entries: entries, size: size)
    }
    let officePackage = values.isPackage == true && ["pages", "key", "numbers"].contains(ext)
    guard values.isRegularFile == true || officePackage, owned || (!ext.isEmpty &&
      !["app", "pkg", "dmg", "zip", "webloc", "url", "m3u", "m3u8"].contains(ext))
    else { return Preview(info: info, revision: revision) }

    var image: NSImage?
    var dimensions: String?
    var duration: String?
    if !owned, !picture {
      let code = ["swift","ts","tsx","js","jsx","mjs","json","css","scss","py","go","rs","java","kt",
                  "sh","sql","rb","php","yaml","yml","toml","xml","cpp","hpp","c","h","cs","dart","html","vue"].contains(ext)
      if code || ["txt","md","markdown","tsv","csv","log"].contains(ext),
         let file = try? FileHandle(forReadingFrom: url) {
        defer { try? file.close() }
        if let bytes = try? file.read(upToCount: 6144), !bytes.contains(0) {
          let sample = String(decoding: bytes, as: UTF8.self)
          if !sample.isEmpty && !sample.prefix(400).contains("�") {
            return Preview(info: info, revision: revision, snippet: sample, sourceCode: code)
          }
        }
      }
    }
    if picture {
      (image, dimensions) = decode(url)
    } else if ["mov", "mp4", "m4v", "avi", "mkv", "webm", "mpg", "mpeg"].contains(ext) {
      (image, duration) = await videoFrame(url)
    }
    if image == nil && !owned {
      let factor = max(1, scale)
      let side = CGFloat(maxPreviewPixels) / factor
      let request = QLThumbnailGenerator.Request(
        fileAt: url, size: CGSize(width: side, height: side),
        scale: factor, representationTypes: .thumbnail)
      image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
    }
    return Preview(image: image, info: info, dimensions: dimensions, duration: duration,
                   revision: revision)
  }

  // Skip opening slates and black first frames. This never starts playback.
  nonisolated private static func videoFrame(_ url: URL) async -> (NSImage?, String?) {
    let asset = AVURLAsset(url: url, options: [
      AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue
    ])
    guard let duration = try? await asset.load(.duration), duration.seconds.isFinite,
          duration.seconds > 0, duration.seconds < 31536000 else { return (nil, nil) }
    let generator = AVAssetImageGenerator(asset: asset)
    generator.maximumSize = CGSize(width: maxPreviewPixels, height: maxPreviewPixels)
    generator.appliesPreferredTrackTransform = true
    let time = CMTime(seconds: min(12, duration.seconds * 0.2), preferredTimescale: 600)
    let seconds = Int(duration.seconds.rounded(.up))
    let label = seconds >= 3600
      ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
      : String(format: "%d:%02d", seconds / 60, seconds % 60)
    guard let frame = try? await generator.image(at: time) else { return (nil, label) }
    return (NSImage(cgImage: PreviewCrop.removingBars(frame.image), size: .zero), label)
  }

  // Never recurse, read file contents or follow links inside a folder.
  nonisolated private static func folderSample(_ url: URL) -> [String] {
    guard let entries = FileManager.default.enumerator(
      at: url, includingPropertiesForKeys: [],
      options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants, .skipsPackageDescendants])
    else { return [] }
    var names = [String]()
    for case let child as URL in entries {
      names.append(child.lastPathComponent)
      if names.count == 3 { break }
    }
    return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
  }

  nonisolated private static func decode(_ url: URL) -> (NSImage?, String?) {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return (nil, nil) }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceThumbnailMaxPixelSize: maxPreviewPixels,
    ]
    let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    var dimensions: String?
    if let width = props?[kCGImagePropertyPixelWidth] as? Int,
       let height = props?[kCGImagePropertyPixelHeight] as? Int {
      let rotated = (5...8).contains(props?[kCGImagePropertyOrientation] as? Int ?? 1)
      dimensions = rotated ? "\(height) × \(width)" : "\(width) × \(height)"
    }
    guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { return (nil, dimensions) }
    return (NSImage(cgImage: cg, size: .zero), dimensions)
  }
}
