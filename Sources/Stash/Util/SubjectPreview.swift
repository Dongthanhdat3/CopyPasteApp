import AppKit
import ImageIO

// Use first-party public endpoints only. No cookies, redirects, page scripts
// or requests to image hosts supplied by arbitrary markup.
private final class LimitedResource: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  let limit: Int
  private var bytes = Data()
  private var result: CheckedContinuation<Data?, Never>?
  private var valid = false
  private let state = NSLock()
  private var cancelled = false
  private let headOnly: Bool
  private var capturedHead = false
  private let documentsOnly: Bool
  private(set) var documentType: String?
  init(_ limit: Int, headOnly: Bool = false, documentsOnly: Bool = false) {
    self.documentsOnly = documentsOnly
    self.limit = limit
    self.headOnly = headOnly
  }
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) { completionHandler(nil) }
  func urlSession(
    _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
  ) {
    documentType = DocumentThumbnail.fileType(response.mimeType)
    valid =
      (response as? HTTPURLResponse)?.statusCode == 200
      && (!documentsOnly || documentType != nil)
      && (headOnly || response.expectedContentLength <= limit)
    completionHandler(valid ? .allow : .cancel)
  }
  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    if headOnly {
      guard !capturedHead else { return }
      // Social and music previews need only the head. Do not download a
      // full client-side application while the user is moving the strip.
      let start = max(0, bytes.count - 6)
      bytes.append(data.prefix(limit - bytes.count))
      if bytes.count == limit
        || bytes.range(of: Data("</head>".utf8), in: start..<bytes.count) != nil
      {
        capturedHead = true
        dataTask.cancel()
      }
    } else if bytes.count + data.count > limit {
      valid = false
      dataTask.cancel()
    } else {
      bytes.append(data)
    }
  }
  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    let continuation = state.withLock {
      defer { result = nil }
      return result
    }
    continuation?.resume(returning: valid && (error == nil || capturedHead) ? bytes : nil)
    session.finishTasksAndInvalidate()
  }
  func read(_ url: URL) async -> Data? {
    guard !Task.isCancelled else { return nil }
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    config.httpShouldSetCookies = false
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.timeoutIntervalForResource = 4
    let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    let task = session.dataTask(with: url)
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        let shouldStart = state.withLock {
          guard !cancelled else { return false }
          result = continuation
          return true
        }
        if shouldStart { task.resume() } else { continuation.resume(returning: nil) }
      }
    } onCancel: {
      self.state.withLock { self.cancelled = true }
      task.cancel()
    }
  }
}

enum SubjectPreview {
  struct Job {
    let title: String?
    let company: String
    let logo: URL?
  }
  static func job(_ data: Data) -> Job? {
    let html = String(decoding: data, as: UTF8.self)
    guard
      let re = try? NSRegularExpression(
        pattern: #"(?is)<script\b[^>]*application/ld\+json[^>]*>(.*?)</script\s*>"#)
    else { return nil }
    for match in re.matches(in: html, range: NSRange(html.startIndex..., in: html)).prefix(24) {
      guard let range = Range(match.range(at: 1), in: html),
        let root = try? JSONSerialization.jsonObject(with: Data(html[range].utf8))
      else { continue }
      typealias Node = [String: Any]
      let nodes = root as? [Node] ?? (root as? Node)?["@graph"] as? [Node] ?? [root as? Node ?? [:]]
      for node in nodes
      where (node["@type"] as? String) == "JobPosting"
        || (node["@type"] as? [String])?.contains("JobPosting") == true
      {
        guard
          let org = node["hiringOrganization"] as? Node
            ?? (node["hiringOrganization"] as? [Node])?.first,
          let name = org["name"] as? String, !name.isEmpty
        else { continue }
        let src = org["logo"] as? String ?? (org["logo"] as? Node)?["url"] as? String
        return Job(
          title: (node["title"] as? String).flatMap(LinkIdentity.readable),
          company: String(name.prefix(120)), logo: src.flatMap(URL.init(string:)))
      }
    }
    return nil
  }
  private static func image(_ url: URL, icon: Bool = false) async -> CGImage? {
    guard let data = await LimitedResource(icon ? 2_000_000 : 25_000_000).read(url),
      !Task.isCancelled, let source = CGImageSourceCreateWithData(data as CFData, nil)
    else { return nil }
    let count = icon && (CGImageSourceGetType(source) as String?) == "com.microsoft.ico"
      ? min(CGImageSourceGetCount(source), 16) : 1
    var index = 0
    var best = 0
    for i in 0..<count {
      guard let props = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any],
        let width = props[kCGImagePropertyPixelWidth] as? Int,
        let height = props[kCGImagePropertyPixelHeight] as? Int,
        (1...24576).contains(width), (1...24576).contains(height), width * height <= 64_000_000
      else { continue }
      if width * height > best { best = width * height; index = i }
    }
    guard best > 0 else { return nil }
    let decoded = CGImageSourceCreateThumbnailAtIndex(
      source, index,
      [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: icon ? 384 : 960,
      ] as CFDictionary)
    return icon ? decoded : decoded.map(PreviewCrop.removingBars)
  }
  // Parse a bounded public head off the UI thread. Never execute page scripts.
  struct Artwork {
    let title: String?
    let image: URL
  }
  struct Head {
    let title: String?
    let photos: [URL]
    let icons: [URL]
  }

  private static let tags = try! NSRegularExpression(pattern: #"(?i)<(?:meta|link)\b[^<>]{1,4096}>"#)
  private static let fields = try! NSRegularExpression(
    pattern: #"(?i)\s(property|name|content|itemprop|rel|href|sizes)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'<>]+))"#)
  private static let titleTag = try! NSRegularExpression(pattern: #"(?is)<title\b[^>]*>([^<]{1,512})</title\s*>"#)

  static func artwork(_ data: Data, for site: String, base: URL? = nil) -> Artwork? {
    guard let card = head(data, for: site, base: base), let first = card.photos.first else { return nil }
    return Artwork(title: card.title, image: first)
  }

  static func blocked(_ text: String?) -> Bool {
    guard let title = text?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
      return false
    }
    return ["log in", "login", "sign in", "đăng nhập", "facebook – log", "facebook - log",
            "facebook – đăng nhập", "facebook - đăng nhập", "you must log in", "before you continue",
            "this content isn't available", "nội dung này hiện không hiển thị",
            "access denied", "just a moment...", "verify you are human"].contains(where: title.hasPrefix)
  }

  static func head(_ data: Data, for site: String, base: URL? = nil) -> Head? {
    let html = String(decoding: data.prefix(400_000), as: UTF8.self)
    let end = html.range(of: "</head>", options: .caseInsensitive)?.lowerBound ?? html.endIndex
    let region = NSRange(html.startIndex..<end, in: html)
    var metadata = [String: [String]]()
    var icons = [(url: String, rank: Int)]()
    for tag in tags.matches(in: html, range: region).prefix(256) {
      var attributes = [String: String]()
      for attribute in fields.matches(in: html, range: tag.range) {
        guard let name = Range(attribute.range(at: 1), in: html),
          let text = Range(attribute.range(at: 2), in: html)
            ?? Range(attribute.range(at: 3), in: html)
            ?? Range(attribute.range(at: 4), in: html)
        else { continue }
        attributes[html[name].lowercased()] = String(html[text])
      }
      if let value = attributes["content"], !value.isEmpty {
        for field in ["property", "name", "itemprop"] {
          if let key = attributes[field]?.lowercased() { metadata[key, default: []].append(value) }
        }
      }
      guard let href = attributes["href"], let rel = attributes["rel"]?.lowercased() else { continue }
      let names = rel.split(whereSeparator: \.isWhitespace)
      if names.contains("image_src") { metadata["image_src", default: []].append(href) }
      let touch = names.contains("apple-touch-icon") || names.contains("apple-touch-icon-precomposed")
      if touch || names.contains("icon") {
        let size = attributes["sizes"]?.lowercased().split(whereSeparator: \.isWhitespace)
          .compactMap { Int($0.prefix(while: \.isNumber)) }.max() ?? (touch ? 180 : 32)
        // Rank touch icons ahead of tiny tabs, with a raster option before SVG.
        let svg = href.lowercased().split(separator: "?").first?.hasSuffix(".svg") == true
        icons.append((href, svg ? 0 : min(512, size)))
      }
    }
    var htmlTitle: String?
    if let match = titleTag.firstMatch(in: html, range: region),
       let range = Range(match.range(at: 1), in: html) { htmlTitle = String(html[range]) }
    let structured = structuredCard(html, region)
    let heading = (site == "scribd.com" ? metadata["og:title"]?.last : metadata["og:title"]?.first) ?? metadata["twitter:title"]?.first
      ?? structured.name ?? htmlTitle
    guard !blocked(heading), !blocked(htmlTitle) else { return nil }
    let keys = ["og:image:secure_url", "og:image", "og:image:url", "twitter:image",
                "twitter:image:src", "image_src", "thumbnailurl", "image"]
    func checked(_ candidates: [String]) -> [URL] {
      var seen = Set<URL>()
      var valid = [URL]()
      for value in candidates {
        let raw = PreviewText.decoded(value).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, raw.utf8.count <= 8192,
          let url = URL(string: raw, relativeTo: base)?.absoluteURL,
          url != base, safeImage(url, for: site, base: base), seen.insert(url).inserted
        else { continue }
        valid.append(url)
        if valid.count == 6 { break }
      }
      return valid
    }
    let logos = checked(icons.sorted { $0.rank > $1.rank }.map(\.url) + structured.logos)
    let photos = checked(keys.flatMap { metadata[$0] ?? [] } + structured.urls).filter {
      !logos.contains($0) && $0.pathExtension.lowercased() != "ico"
        && !(site == "Facebook" && $0.host?.hasPrefix("static.") == true)
    }
    return Head(title: heading.flatMap(LinkIdentity.readable), photos: photos, icons: logos)
  }

  private static let schemaTag = try! NSRegularExpression(
    pattern: #"(?is)<script\b[^>]{0,1024}application/ld\+json[^>]*>(.*?)</script\s*>"#)

  // A publisher's logo stays separate from the article, group or album it describes.
  private static func structuredCard(_ html: String, _ range: NSRange)
    -> (name: String?, urls: [String], logos: [String])
  {
    typealias Object = [String: Any]
    func urls(_ value: Any?) -> [String] {
      guard let value else { return [] }
      return (value as? [Any] ?? [value]).prefix(6).compactMap { item -> String? in
        let object = item as? Object
        return item as? String ?? object?["contentUrl"] as? String ?? object?["url"] as? String
          ?? object?["uri"] as? String
      }
    }
    var logos = [String]()
    var images = [String]()
    var name: String?
    for match in schemaTag.matches(in: html, range: range).prefix(10) {
      guard let r = Range(match.range(at: 1), in: html),
        let json = try? JSONSerialization.jsonObject(with: Data(html[r].utf8)) else { continue }
      let nodes = json as? [Object] ?? (json as? Object)?["@graph"] as? [Object] ?? [json as? Object ?? [:]]
      for node in nodes.prefix(60) {
        let kind = node["@type"] as? String ?? ""
        if ["Organization", "WebSite", "Corporation"].contains(kind) {
          logos += urls(node["logo"])
          continue
        }
        guard kind != "BreadcrumbList", images.isEmpty else { continue }
        for key in ["coverPhoto", "primaryImageOfPage", "thumbnailUrl", "image"] {
          let candidates = urls(node[key])
          if !candidates.isEmpty {
            name = node["headline"] as? String ?? node["name"] as? String
            images = candidates
            break
          }
        }
      }
    }
    return (name, images, logos)
  }

  private static func safeImage(_ url: URL, for site: String, base: URL? = nil) -> Bool {
    guard url.scheme == "https", url.port == nil, url.user == nil, url.password == nil,
      let host = url.host?.lowercased(), !host.contains("%"),
      LinkIdentity(url.absoluteString)?.permitsLoading == true
    else { return false }
    if let base, base.scheme == "https", host == base.host?.lowercased() { return true }
    let allowed: [String]
    switch site {
    case "GitHub": allowed = ["opengraph.githubassets.com","repository-images.githubusercontent.com","avatars.githubusercontent.com"]
    case "Vimeo": allowed = ["vimeocdn.com"]
    case "Reddit": allowed = ["i.redd.it","preview.redd.it","external-preview.redd.it"]
    case "Pinterest": allowed = ["i.pinimg.com"]
    case "X": allowed = ["pbs.twimg.com"]
    case "SoundCloud": allowed = ["sndcdn.com"]
    case "TikTok": allowed = ["tiktokcdn.com","tiktokcdn-us.com"]
    case "LinkedIn": allowed = ["media.licdn.com"]
    case "Apple Music","Apple Podcasts": allowed = ["mzstatic.com"]
    case "YouTube": allowed = ["ytimg.com", "yt3.ggpht.com", "yt3.googleusercontent.com"]
    case "scribd.com": allowed = ["scribdassets.com"]
    case "Facebook": allowed = ["fbcdn.net"]
    case "Instagram": allowed = ["cdninstagram.com", "fbcdn.net"]
    case "Spotify": allowed = ["i.scdn.co", "image-cdn-ak.spotifycdn.com"]
    case "TopCV": allowed = ["topcv.vn"]
    case "JobsGO": allowed = ["jobsgo.vn"]
    case "vietnamworks.com": allowed = ["vietnamworks.com"]
    default: return false
    }
    return allowed.contains { host == $0 || host.hasSuffix("." + $0) }
  }

  private static func publicPreview(_ info: LinkIdentity) async -> (String?, CGImage?, Job?)? {
    let jobPage =
      (info.host == "topcv.vn"
        && (info.url.path.hasPrefix("/viec-lam/")
          || info.url.path.hasPrefix("/brand/")))
      || (["jobsgo.vn", "vietnamworks.com"].contains(info.host) && info.url.pathExtension == "html")
    let profile =
      ["Facebook", "Instagram", "YouTube"].contains(info.brand) && info.accountLabel != nil
    let music =
      info.brand == "Spotify"
      && ["track", "album", "artist", "episode", "playlist"]
        .contains(info.url.pathComponents.dropFirst().first ?? "")
    guard jobPage || profile || music, info.url.scheme == "https", info.url.port == nil,
      var url = URLComponents(url: info.previewKey, resolvingAgainstBaseURL: false)
    else { return nil }
    url.fragment = nil
    // Do not replace a query-specific post with a profile avatar.
    if profile {
      let meaningful = (url.queryItems ?? []).filter {
        !["fbclid", "mibextid", "igsh", "si", "ref", "locale"].contains($0.name)
          && !$0.name.hasPrefix("utm_")
      }
      guard
        meaningful.isEmpty
          || (url.path == "/profile.php" && meaningful.count == 1
            && meaningful.first?.name == "id")
      else { return nil }
      url.queryItems = meaningful.isEmpty ? nil : meaningful
    } else {
      url.query = nil
    }
    guard let target = url.url,
      let data = await LimitedResource(jobPage ? 1_500_000 : 400_000, headOnly: !jobPage).read(
        target),
      !Task.isCancelled
    else { return nil }
    let employer = jobPage ? job(data) : nil
    if let logo = employer?.logo, safeImage(logo, for: info.brand),
      let pixels = await image(logo)
    {
      return (employer?.title, pixels, employer)
    }
    if let card = head(data, for: info.brand, base: target),
      let pixels = await firstPhoto(card.photos)
    {
      return (employer?.title ?? card.title, pixels, employer)
    }
    guard let employer else { return nil }
    return (employer.title, nil, employer)
  }

  private static func firstPhoto(_ candidates: [URL]) async -> CGImage? {
    for url in candidates.prefix(2) {
      guard !Task.isCancelled else { return nil }
      if let pixels = await image(url), pixels.width >= 96, pixels.height >= 64 { return pixels }
    }
    return nil
  }

  struct Result {
    let title: String?
    let photo: CGImage?
    let icon: CGImage?
  }

  // Only inspect public, query-free pages. If an icon is still missing, request
  // favicon.ico from the origin alone, never forward a clipboard URL to an icon service.
  static func fallback(_ info: LinkIdentity, needsIcon: Bool = true) async -> Result? {
    guard info.permitsLoading, !info.map, info.url.scheme == "https", info.url.port == nil,
      info.clipVideoID == nil, info.groupCoverURL == nil
    else { return nil }
    var card: Head?
    if info.url.query == nil,
      let data = await LimitedResource(400_000, headOnly: true).read(info.url), !Task.isCancelled {
      card = head(data, for: info.brand, base: info.url)
      if let card, let photo = await firstPhoto(card.photos) {
        return Result(title: card.title, photo: photo, icon: nil)
      }
    }
    if needsIcon, info.bundledArtwork == nil, !Task.isCancelled {
      var choices = card?.icons ?? []
      if let origin = URL(string: "/favicon.ico", relativeTo: info.url)?.absoluteURL,
        origin != info.url, !choices.contains(origin), safeImage(origin, for: info.brand, base: info.url) {
        choices.append(origin)
      }
      for url in choices.prefix(3) {
        if let logo = await image(url, icon: true), logo.width >= 16, logo.height >= 16 {
          return Result(title: card?.title, photo: nil, icon: logo)
        }
      }
    }
    return card.map { Result(title: $0.title, photo: nil, icon: nil) }
  }

  private struct Video: Decodable {
    let title: String
    let author_name: String
  }
  private static func video(_ url: URL) async -> Video? {
    guard let data = await LimitedResource(65536).read(url) else { return nil }
    return try? JSONDecoder().decode(Video.self, from: data)
  }
  @MainActor static func load(_ info: LinkIdentity) async -> PagePreview? {
    guard info.permitsLoading, PagePreviews.permitted else { return nil }
    if let ext = info.documentExtension {
      let name = info.url.lastPathComponent
      guard info.url.scheme == "https", info.url.port == nil,
        let data = await LimitedResource(16 * 1024 * 1024).read(info.url),
        let pixels = await DocumentThumbnail.render(data, ext: ext), PagePreviews.permitted
      else { return PagePreview(name, nil) }
      return PagePreview(name, NSImage(cgImage: pixels, size: .zero))
    }
    if info.downloadRoute {
      let resource = LimitedResource(16 * 1024 * 1024, documentsOnly:true)
      if let bytes = await resource.read(info.url), let ext = resource.documentType,
         PagePreviews.permitted, let image = await DocumentThumbnail.render(bytes,ext:ext),
         PagePreviews.permitted {
        return PagePreview(info.url.lastPathComponent,NSImage(cgImage:image,size:.zero))
      }
    }
    if let target = info.scribdDocument,
      let data = await LimitedResource(400_000, headOnly: true).read(target),
      let card = head(data, for: info.brand, base: target),
      let pixels = await firstPhoto(card.photos), PagePreviews.permitted {
      return PagePreview(card.title, NSImage(cgImage: pixels, size: .zero))
    }
    if let id = info.clipVideoID,
      let api = URL(
        string:
          "https://www.youtube.com/oembed?format=json&url=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3D"
          + id),
      let photo = URL(string: "https://i.ytimg.com/vi/" + id + "/hqdefault.jpg")
    {
      async let details = video(api)
      let thumbnail = await image(photo).map { NSImage(cgImage: $0, size: .zero) }
      guard PagePreviews.permitted else { return nil }
      if let thumbnail { PagePreviews.publishPhoto(thumbnail, for: info) }
      let record = await details
      guard record != nil || thumbnail != nil else { return nil }
      return PagePreview(record?.title, thumbnail, credit: record?.author_name)
    }
    // A public image URL often has no HTML or Open Graph metadata.
    if info.url.scheme == "https", info.url.port == nil, info.url.query == nil,
      ["jpg", "jpeg", "png", "webp", "heic", "avif", "gif"].contains(info.url.pathExtension.lowercased()),
      let pixels = await image(info.url), PagePreviews.permitted {
      return PagePreview(nil, NSImage(cgImage: pixels, size: .zero))
    }
    if let (title, pixels, job) = await publicPreview(info) {
      let bitmap = pixels.map { NSImage(cgImage: $0, size: .zero) }
      if let job { return PagePreview(title, nil, icon: bitmap, credit: job.company) }
      return PagePreview(title, bitmap)
    }
    return nil
  }
}
