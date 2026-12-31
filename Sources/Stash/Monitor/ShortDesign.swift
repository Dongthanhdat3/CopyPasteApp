import Foundation

// Resolve only provider-owned short links. Never follow the redirect, use browser
// cookies or send the resulting private link to a metadata service.
final class ShortDesign: NSObject, URLSessionTaskDelegate {
  func urlSession(_ session: URLSession, task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
      completionHandler: @escaping (URLRequest?) -> Void) {
    completionHandler(nil)
  }

  @MainActor private static var recent: [URL:(Date, URL)] = [:]
  @MainActor static func cached(_ url:URL) -> URL? {
    guard let entry = recent[url], Date().timeIntervalSince(entry.0) < 300 else { return nil }
    return entry.1
  }
  // A short link can serve an HTML interstitial instead of a redirect.
  // Only trust an explicit, unambiguous Canva canonical or og:url. Never
  // follow markup links, run JS or extract a random project from page text.
  static func canonical(_ data: Data) -> URL? {
    let html = String(decoding:data.prefix(65536),as:UTF8.self)
    let header = String(html.prefix(upTo: html.range(of:"</head>",options:.caseInsensitive)?.lowerBound ?? html.endIndex))
    guard let tags = try? NSRegularExpression(pattern:#"(?i)<(?:meta|link)\s[^>]{1,3000}>"#),
          let attrs = try? NSRegularExpression(pattern:#"(?i)\s(rel|property|content|href)\s*=\s*["']([^"']*)["']"#) else { return nil }
    var result: URL?
    for hit in tags.matches(in:header,range:NSRange(header.startIndex...,in:header)).prefix(80) {
      var fields = [String:String]()
      for field in attrs.matches(in:header,range:hit.range) {
        guard let name = Range(field.range(at:1),in:header), let value = Range(field.range(at:2),in:header) else { continue }
        fields[header[name].lowercased()] = String(header[value])
      }
      let raw = fields["rel"]?.lowercased() == "canonical" ? fields["href"] :
        (fields["property"]?.lowercased() == "og:url" ? fields["content"] : nil)
      guard let raw, let url = URL(string:raw.replacingOccurrences(of:"&amp;",with:"&")),
            BrowserSubject.designKey(url) != nil else { continue }
      if let result, !BrowserSubject.matches(result.absoluteString,url) || !BrowserSubject.matches(url.absoluteString,result) { return nil }
      result = url
    }
    return result
  }

  static func permitsTarget(_ target: URL, from source: URL) -> Bool {
    if BrowserSubject.isShortDesign(source) { return BrowserSubject.designKey(target) != nil }
    return BrowserSubject.isShortForm(source) && target.host == "docs.google.com" &&
      target.path.hasPrefix("/forms/") && BrowserSubject.isDocument(target)
  }

  @MainActor static func resolve(_ url: URL) async -> URL? {
    guard BrowserSubject.needsResolution(url), !Task.isCancelled else { return nil }
    if let target = cached(url) { return target }
    let config = URLSessionConfiguration.ephemeral
    config.httpShouldSetCookies = false
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.urlCache = nil
    config.timeoutIntervalForResource = 4
    let session = URLSession(configuration: config, delegate: ShortDesign(), delegateQueue:nil)
    defer { session.invalidateAndCancel() }
    guard var parts = URLComponents(url:url,resolvingAgainstBaseURL:false) else { return nil }
    parts.query = nil
    guard let clean = parts.url else { return nil }
    var request = URLRequest(url:clean)
    for method in ["HEAD","GET"] {
      guard !Task.isCancelled else { return nil }
      request.httpMethod = method
      guard let (bytes,response) = try? await session.bytes(for:request) else { continue }
      defer { bytes.task.cancel() }
      guard let http = response as? HTTPURLResponse else { continue }
      let resolved: URL?
      if (300...399).contains(http.statusCode), let next = http.value(forHTTPHeaderField:"Location") {
        resolved = URL(string:next,relativeTo:clean)?.absoluteURL
      } else if BrowserSubject.isShortDesign(url), method == "GET", http.statusCode == 200, http.mimeType == "text/html" {
        var data = Data()
        do {
          for try await byte in bytes {
            data.append(byte)
            if data.count >= 65536 || Task.isCancelled { break }
          }
        } catch { return nil }
        resolved = canonical(data)
      } else { continue }
      guard !Task.isCancelled, let target = resolved, permitsTarget(target,from:url) else { continue }
      if recent.count >= 40 { recent.removeAll() }
      recent[url] = (Date(),target)
      return target
    }
    return nil
  }
}
