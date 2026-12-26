import AppKit

@MainActor enum LinkTitle {
  static func copied(_ board: NSPasteboard, address: String, html: Data?) -> String? {
    guard let link = LinkIdentity(address) else { return nil }
    var options = [board.string(forType: .init("public.url-name"))]
    if let list = board.propertyList(forType: .init("WebURLsWithTitlesPboardType")) as? [[String]],
      list.count == 2, let index = list[0].firstIndex(of: address), list[1].indices.contains(index)
    {
      options.append(list[1][index])
    }
    if let moz = board.string(forType: .init("text/x-moz-url"))?.components(separatedBy: .newlines),
      moz.first == address, moz.count > 1
    {
      options.append(moz[1])
    }
    if let html, html.count <= 65536, let snippet = String(data: html, encoding: .utf8) {
      // Accept only the text of a matching anchor. Never render untrusted HTML.
      let escaped = NSRegularExpression.escapedPattern(
        for: address.replacingOccurrences(of: "&", with: "&amp;"))
      if let pattern = try? NSRegularExpression(
        pattern: #"(?i:<a\b[^>]*?\shref\s*=\s*["'])"# + escaped
          + #"["'][^>]*>((?:[^<]|<(?!/[aA]>)[^>]{1,256}>){1,512}?)</[aA]>"#,
        options: []),
        let m = pattern.firstMatch(in: snippet, range: NSRange(snippet.startIndex..., in: snippet)),
        let r = Range(m.range(at: 1), in: snippet)
      {
        options.append(
          String(snippet[r]).replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression).replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(
            of: "&quot;", with: "\""))
      }
    }
    for candidate in options.compactMap({ $0 }) {
      if let title = BrowserSubject.subject(candidate, for: link), title != address,
        title.lowercased() != link.host
      {
        return title
      }
    }
    return nil
  }
}
