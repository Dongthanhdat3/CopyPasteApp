import Foundation

// Resolve only Canva's own short link. Never follow the redirect, use browser
// cookies or send the resulting private link to a metadata service.
final class ShortDesign: NSObject, URLSessionTaskDelegate {
  func urlSession(_ session: URLSession, task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
      completionHandler: @escaping (URLRequest?) -> Void) {
    completionHandler(nil)
  }

  static func resolve(_ url: URL) async -> URL? {
    guard BrowserSubject.isShortDesign(url), !Task.isCancelled else { return nil }
    let config = URLSessionConfiguration.ephemeral
    config.httpShouldSetCookies = false
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.urlCache = nil
    config.timeoutIntervalForResource = 4
    let session = URLSession(configuration: config, delegate: ShortDesign(), delegateQueue:nil)
    defer { session.invalidateAndCancel() }
    var request = URLRequest(url:url)
    request.httpMethod = "HEAD"
    guard let (_, response) = try? await session.data(for:request),
          let http = response as? HTTPURLResponse, (300...399).contains(http.statusCode),
          let next = http.value(forHTTPHeaderField:"Location"), let target = URL(string:next),
          BrowserSubject.designKey(target) != nil else { return nil }
    return target
  }
}
