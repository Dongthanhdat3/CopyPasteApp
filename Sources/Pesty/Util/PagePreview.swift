import AppKit
import ImageIO
import LinkPresentation
import MapKit
import Observation
import UniformTypeIdentifiers

final class PagePreview {
  let title: String?
  let photo: NSImage?
  let icon: NSImage?
  let pin: Bool
  let credit: String?
  let created = Date()
  init(
    _ title: String?, _ photo: NSImage?, pin: Bool = false, icon: NSImage? = nil,
    credit: String? = nil
  ) {
    self.credit = credit
    self.icon = icon
    self.title = title
    self.photo = photo
    self.pin = pin
  }
}

@Observable @MainActor final class PreviewGate {
  static let shared = PreviewGate()
  var open = false {
    didSet { if !open { PagePreviews.discardWaiting() } }
  }
}

// Resolve short map links only to known map hosts of the same provider.
private final class MapRedirect: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
  static func resolve(_ info: LinkIdentity) async -> LinkIdentity {
    guard ["maps.apple", "maps.app.goo.gl", "goo.gl"].contains(info.host), info.map,
      info.url.scheme == "https"
    else { return info }
    let config = URLSessionConfiguration.ephemeral
    config.httpShouldSetCookies = false
    config.urlCache = nil
    config.timeoutIntervalForRequest = 3
    let session = URLSession(configuration: config, delegate: MapRedirect(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    var request = URLRequest(url: info.url)
    request.httpMethod = "HEAD"
    guard let (_, result) = try? await session.data(for: request),
      let http = result as? HTTPURLResponse,
      let next = http.value(forHTTPHeaderField: "Location"), let target = LinkIdentity(next),
      target.map, target.url.scheme == "https", target.permitsLoading,
      info.host == "maps.apple"
        ? target.host == "maps.apple.com"
        : ["google.com", "maps.google.com", "google.com.vn", "maps.google.com.vn"].contains(
          target.host)
    else { return info }
    return target
  }
}

@MainActor enum PagePreviews {
  static let changed = Notification.Name("vn.cp.pagePreviewChanged")

  // An ordinary back-scroll must find the most recently displayed images.
  // Keep decoded pixels in a bounded, process-only LRU, independent of the
  // lifetime of the LazyHStack cells. Cache misses never read from disk.
  private struct Entry {
    let page: PagePreview
    let bytes: Int
    var used: UInt64
  }
  private static var cache = [URL: Entry]()
  private static var bytes = 0
  private static var clock: UInt64 = 0
  private static let limit = 40 * 1024 * 1024

  static func peek(_ info: LinkIdentity) -> PagePreview? {
    let key = info.previewKey
    guard let page = cache[key]?.page else { return nil }
    clock &+= 1
    cache[key]?.used = clock
    return page
  }

  private static func remember(_ page: PagePreview, at url: URL) {
    let cost = [page.photo, page.icon].compactMap { $0 }.reduce(0) { sum, image in
      sum + image.representations.reduce(0) { total, rep in
        total + max(1, rep.pixelsWide) * max(1, rep.pixelsHigh) * 4
      }
    }
    guard cost <= limit else { return }
    bytes -= cache.removeValue(forKey: url)?.bytes ?? 0
    while cache.count >= 128 || bytes + cost > limit {
      guard let oldest = cache.min(by: { $0.value.used < $1.value.used }) else { break }
      cache.removeValue(forKey: oldest.key)
      bytes -= oldest.value.bytes
    }
    clock &+= 1
    cache[url] = Entry(page: page, bytes: cost, used: clock)
    NotificationCenter.default.post(name: changed, object: url)
  }

  // Only the viewers waiting for an image belong to SwiftUI. A started
  // fetch belongs to the cache, so recycling a card cannot restart a download.
  private final class Request {
    let id = UUID()
    let info: LinkIdentity
    var listeners = [UUID: CheckedContinuation<PagePreview?, Never>]()
    var task: Task<Void, Never>?
    init(_ info: LinkIdentity) { self.info = info }
    func finish(_ result: PagePreview?) {
      for listener in listeners.values { listener.resume(returning: result) }
      listeners.removeAll()
    }
  }
  private static var requests = [URL: Request]()
  private static var queue = [URL]()
  private static var running = 0
  @TaskLocal private static var requestID: UUID?

  fileprivate static func discardWaiting() {
    for url in queue { requests.removeValue(forKey: url)?.finish(nil) }
    queue.removeAll()
  }

  static func clear() {
    discardWaiting()
    for request in requests.values {
      request.task?.cancel()
      request.finish(nil)
    }
    requests.removeAll()
    running = 0
    cache.removeAll()
    bytes = 0
    NotificationCenter.default.post(name: changed, object: nil)
  }

  static var permitted: Bool {
    !Task.isCancelled && (requestID != nil || PreviewGate.shared.open)
  }

  static func publishPhoto(_ image: NSImage, for info: LinkIdentity) {
    guard permitted, let id = requestID, requests[info.previewKey]?.id == id else { return }
    remember(PagePreview(nil, image), at: info.previewKey)
  }

  static func load(_ info: LinkIdentity) async -> PagePreview? {
    guard permitted, info.permitsLoading else { return nil }
    let url = info.previewKey
    if requests[url] == nil, let hit = peek(info),
      Date().timeIntervalSince(hit.created) < (hit.photo == nil ? 90 : 1800)
    {
      return hit
    }
    let token = UUID()
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        guard !Task.isCancelled, PreviewGate.shared.open else {
          continuation.resume(returning: nil)
          return
        }
        if requests[url] == nil {
          requests[url] = Request(info)
          queue.append(url)
        }
        requests[url]?.listeners[token] = continuation
        drain()
      }
    } onCancel: {
      Task { @MainActor in
        guard let request = requests[url] else { return }
        request.listeners.removeValue(forKey: token)?.resume(returning: nil)
        if request.task == nil && request.listeners.isEmpty {
          requests.removeValue(forKey: url)
          queue.removeAll { $0 == url }
        }
      }
    }
  }

  private static func drain() {
    while running < 4, PreviewGate.shared.open, !queue.isEmpty {
      let url = queue.removeFirst()
      guard let request = requests[url] else { continue }
      running += 1
      request.task = Task { @MainActor in
        guard !Task.isCancelled, requests[url] === request else { return }
        let result = await $requestID.withValue(request.id) { await fetch(request.info) }
        guard !Task.isCancelled, requests[url] === request else { return }
        requests.removeValue(forKey: url)
        running -= 1
        // Keep a good image through a transient metadata or refresh failure.
        let page: PagePreview
        if result.photo == nil, let prior = cache[url]?.page, prior.photo != nil {
          page = PagePreview(result.title ?? prior.title, prior.photo, pin: prior.pin,
            icon: result.icon ?? prior.icon, credit: result.credit ?? prior.credit)
        } else {
          page = result
        }
        remember(page, at: url)
        request.finish(page)
        drain()
      }
    }
  }
  private static func fetch(_ info: LinkIdentity) async -> PagePreview {
    var resolved = info
    if info.map {
      resolved = await MapRedirect.resolve(info)
      if let result = await mapPreview(resolved) { return result }
      if resolved.coordinate != nil || resolved.place != nil {
        return PagePreview(resolved.place, nil)
      }
    } else if let focused = await SubjectPreview.load(info) {
      return focused
    }
    guard permitted else { return PagePreview(nil, nil) }
    let provider = LPMetadataProvider()
    provider.timeout = 6
    provider.shouldFetchSubresources = true
    let meta = await withTaskCancellationHandler {
      try? await provider.startFetchingMetadata(for: info.previewKey)
    } onCancel: {
      provider.cancel()
    }
    guard permitted, !Task.isCancelled else { return PagePreview(resolved.place, nil) }
    guard let meta else {
      let extra = await SubjectPreview.fallback(info)
      return PagePreview(extra?.title ?? resolved.place,
        extra?.photo.map { NSImage(cgImage: $0, size: .zero) },
        icon: extra?.icon.map { NSImage(cgImage: $0, size: .zero) })
    }
    if SubjectPreview.blocked(meta.title) || meta.url.flatMap({ LinkIdentity($0.absoluteString) })?.permitsLoading == false {
      return PagePreview(nil, nil)
    }
    if info.map, let next = meta.url?.absoluteString, let place = LinkIdentity(next), place.map,
      place.url != resolved.url, let map = await mapPreview(place)
    {
      return map
    }
    var title = meta.title?.trimmingCharacters(in: .whitespacesAndNewlines)
    if let text = title,
      text.isEmpty || text.lowercased() == info.host
        || ["access denied", "just a moment...", "apple maps", "google maps", "403 forbidden"]
          .contains(text.lowercased())
    {
      title = nil
    }
    var image: NSImage?
    if permitted, let source = meta.imageProvider { image = await thumbnail(source) }
    var icon: NSImage?
    if let candidate = image, candidate.size.width < 118 || candidate.size.height < 65 {
      icon = candidate
      image = nil
    }
    if image == nil, icon == nil, permitted, info.bundledArtwork == nil, let source = meta.iconProvider {
      icon = await thumbnail(source)
    }
    if image == nil, permitted,
       let extra = await SubjectPreview.fallback(info, needsIcon: icon == nil || (icon?.size.width ?? 0) < 64),
       permitted {
      title = extra.title ?? title
      if let pixels = extra.photo { image = NSImage(cgImage: pixels, size: .zero) }
      if let pixels = extra.icon { icon = NSImage(cgImage: pixels, size: .zero) }
    }
    return PagePreview(title ?? resolved.place, image, icon: icon)
  }
  private static func mapPreview(_ info: LinkIdentity) async -> PagePreview? {
    guard permitted else { return nil }
    var center = info.coordinate
    var label = info.place
    if center == nil, let raw = info.placeID, let id = MKMapItem.Identifier(rawValue: raw) {
      let request = MKMapItemRequest(mapItemIdentifier: id)
      if let item = try? await request.mapItem {
        center = item.location.coordinate
        label = item.name ?? label
      }
    }
    if center == nil, let address = info.place, address.count >= 5,
      let request = MKGeocodingRequest(addressString: address), permitted
    {
      if let matches = try? await request.mapItems, matches.count == 1, let match = matches.first {
        center = match.location.coordinate
      }
    }
    guard permitted, let center else { return nil }
    let options = MKMapSnapshotter.Options()
    options.size = NSSize(width: 456, height: 256)
    options.region = MKCoordinateRegion(
      center: center, latitudinalMeters: 650, longitudinalMeters: 850)
    options.showsBuildings = true
    options.appearance = NSAppearance(named: .aqua)
    let snapshotter = MKMapSnapshotter(options: options)
    let snapshot = await withTaskCancellationHandler {
      try? await snapshotter.start()
    } onCancel: {
      snapshotter.cancel()
    }
    guard permitted, let snapshot else { return nil }
    return PagePreview(label ?? info.title, snapshot.image, pin: true)
  }
  private static func thumbnail(_ provider: NSItemProvider) async -> NSImage? {
    await withCheckedContinuation { continuation in
      provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
        guard let data, data.count <= 12 * 1024 * 1024 else {
          continuation.resume(returning: nil)
          return
        }
        DispatchQueue.global(qos: .utility).async {
          guard let src = CGImageSourceCreateWithData(data as CFData, nil),
            let image = CGImageSourceCreateThumbnailAtIndex(
              src, 0,
              [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: 960,
              ] as CFDictionary)
          else {
            continuation.resume(returning: nil)
            return
          }
          continuation.resume(
            returning: NSImage(
              cgImage: PreviewCrop.removingBars(image), size: .zero))
        }
      }
    }
  }
}

// Only artwork explicitly supplied alongside the copied URL. Keep a bounded,
// memory-only thumbnail. Do not read the source window, DOM, cookies or history.
@MainActor enum ClipboardArtwork {
  private static let images: NSCache<NSURL, NSImage> = {
    let cache = NSCache<NSURL, NSImage>()
    cache.countLimit = 36
    cache.totalCostLimit = 10 * 1024 * 1024
    return cache
  }()
  static let changed = Notification.Name("vn.cp.localArtworkChanged")
  private static var generation = 0
  static func clear() {
    generation &+= 1
    images.removeAllObjects()
    NotificationCenter.default.post(name: changed, object: nil)
  }
  static func cached(_ url: URL) -> NSImage? { images.object(forKey: url as NSURL) }
  static func accept(_ data: Data, for url: URL) {
    guard data.count <= 80 * 1024 * 1024 else { return }
    let url = LinkIdentity(url.absoluteString)?.previewKey ?? url
    let ticket = generation
    Task {
      let result = await Task.detached(priority: .utility) { () -> CGImage? in
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(
          source, 0,
          [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 960,
          ] as CFDictionary)
      }.value
      guard ticket == generation, let result, result.width >= 110, result.height >= 64 else {
        return
      }
      store(result, for: url)
    }
  }
  static func store(_ result: CGImage, for url: URL) {
    let image = NSImage(cgImage: result, size: NSSize(width: result.width, height: result.height))
    images.setObject(image, forKey: url as NSURL, cost: result.width * result.height * 4)
    NotificationCenter.default.post(name: changed, object: url)
  }
}
