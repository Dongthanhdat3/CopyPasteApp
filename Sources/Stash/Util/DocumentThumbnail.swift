import AppKit
import QuickLookThumbnailing
import CoreGraphics

extension LinkIdentity {
  var documentExtension: String? {
    let ext = url.pathExtension.lowercased()
    return ["pdf", "xlsx", "xls", "doc", "docx", "ppt", "pptx", "odt", "ods", "odp", "rtf",
            "pages", "numbers", "key", "csv", "tsv", "txt"].contains(ext) ? ext : nil
  }

  // A download route may not have a filename in its path. Only probe
  // plausible file routes already allowed by the link privacy policy.
  var downloadRoute: Bool {
    guard url.scheme == "https", url.port == nil, permitsLoading else { return false }
    let path = url.pathComponents.map { $0.lowercased() }
    if path.contains(where: { ["download","downloads","export","attachments","files","attachment","file"].contains($0) }) { return true }
    let query = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems ?? []
    return query.contains { ["filename","download","attachment"].contains($0.name.lowercased()) }
  }

  var scribdDocument: URL? {
    guard host == "scribd.com", permitsLoading, url.scheme == "https", url.port == nil,
      url.pathComponents.count >= 3, url.pathComponents[1] == "document",
      url.pathComponents[2].allSatisfy(\.isNumber),
      var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
    parts.host = "www.scribd.com"
    parts.query = nil
    parts.fragment = nil
    return parts.url
  }
}

enum DocumentThumbnail {
  static func fileType(_ mime: String?) -> String? {
    switch mime?.lowercased() {
    case "application/pdf": return "pdf"
    case "application/msword": return "doc"
    case "application/vnd.ms-excel": return "xls"
    case "application/vnd.ms-powerpoint": return "ppt"
    case "application/vnd.openxmlformats-officedocument.wordprocessingml.document": return "docx"
    case "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet": return "xlsx"
    case "application/vnd.openxmlformats-officedocument.presentationml.presentation": return "pptx"
    case "application/vnd.oasis.opendocument.text": return "odt"
    case "application/vnd.oasis.opendocument.spreadsheet": return "ods"
    case "application/vnd.oasis.opendocument.presentation": return "odp"
    case "text/csv": return "csv"
    case "text/tab-separated-values": return "tsv"
    case "application/rtf", "text/rtf": return "rtf"
    default: return nil
    }
  }

  // File extensions are hints only. Never open a viewer, launch a document or
  // use a server-supplied filename. Quick Look owns the format-specific rendering.
  static func render(_ data: Data, ext: String) async -> CGImage? {
    guard !Task.isCancelled, !data.isEmpty, data.count <= 16 * 1024 * 1024 else { return nil }
    if ext == "pdf" {
      guard let provider = CGDataProvider(data: data as CFData),
        let document = CGPDFDocument(provider), document.isUnlocked,
        let page = document.page(at: 1) else { return nil }
      let box = page.getBoxRect(.cropBox)
      let rotated = page.rotationAngle % 180 != 0
      let width = rotated ? box.height : box.width
      let height = rotated ? box.width : box.height
      guard width.isFinite, height.isFinite, width >= 1, height >= 1 else { return nil }
      let scale = 1200 / max(width, height)
      let bounds = CGRect(x: 0, y: 0, width: (width * scale).rounded(.up), height: (height * scale).rounded(.up))
      guard let context = CGContext(data: nil, width: Int(bounds.width), height: Int(bounds.height),
        bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
      context.setFillColor(gray: 1, alpha: 1)
      context.fill(bounds)
      context.concatenate(page.getDrawingTransform(.cropBox, rect: bounds, rotate: 0, preserveAspectRatio: true))
      context.drawPDFPage(page)
      return context.makeImage()
    }
    switch ext {
    case "xlsx", "pptx", "docx", "odt", "ods", "odp", "pages", "numbers", "key":
      guard data.starts(with: [80, 75, 3, 4]) else { return nil }
    case "doc", "xls", "ppt":
      guard data.starts(with: [208, 207, 17, 224, 161, 177, 26, 225]) else { return nil }
    case "rtf": guard data.starts(with: "{\\rtf".utf8) else { return nil }
    case "txt", "csv", "tsv":
      let prefix = String(decoding: data.prefix(512), as: UTF8.self).lowercased()
      guard !prefix.contains("<html"), !prefix.contains("<!doctype"), !prefix.contains("\0") else { return nil }
    default: return nil
    }
    let manager = FileManager.default
    let folder = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    do {
      try manager.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
      defer { try? manager.removeItem(at: folder) }
      let file = folder.appendingPathComponent("preview").appendingPathExtension(ext)
      try data.write(to: file, options: .withoutOverwriting)
      let request = QLThumbnailGenerator.Request(fileAt: file, size: CGSize(width: 550, height: 550),
        scale: 2, representationTypes: .thumbnail)
      let result = try await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
      return result.cgImage
    } catch { return nil }
  }
}
