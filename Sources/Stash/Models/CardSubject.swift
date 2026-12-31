import Foundation

// This is a display hint only. Never replace the text, RTF or pasteboard URL.
enum CardSubject {
  private static let pair = try! NSRegularExpression(
    pattern: #"^\(?([+-]?\d{1,2}(?:\.\d{1,12})?)\s*[,;]\s*([+-]?\d{1,3}(?:\.\d{1,12})?)\)?$"#)
  private static let street = try! NSRegularExpression(
    pattern:
      #"(?i)^(?:số\s+)?\d{1,6}\p{L}?(?:[/-]\d{1,5}\p{L}?)*\s+(?:đường |đ\. |phố |ngõ |hẻm |đại lộ |[^\n,]+(?:\s(?:street|road|avenue|parkway|boulevard|st|rd|ave|lane|way)\b|,\s*(?:phường |p\.|quận |q\.|tp[. ]|huyện |thành phố |hà nội|hồ chí minh|đà nẵng|(?:[A-ZĐ]\p{L}+\s+){1,3}\p{L}+,\s*(?:phường |p\.|q\.|quận |tp[. ]|huyện |thành phố |hà nội|hồ chí minh|đà nẵng))))"#
  )
  static func location(_ item: ClipItem) -> LinkIdentity? {
    guard item.type == .text || item.type == .richText, let raw = item.text,
      raw.utf8.count <= 480
    else { return nil }
    let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
      .precomposedStringWithCanonicalMapping
    guard let first = value.first, first.isNumber || "+-(sSĐđPp".contains(first) else { return nil }
    let range = NSRange(value.startIndex..., in: value)
    var part: URLQueryItem
    if let match = pair.firstMatch(in: value, range: range),
      let a = Range(match.range(at: 1), in: value), let b = Range(match.range(at: 2), in: value),
      let lat = Double(value[a]), let lon = Double(value[b]),
      abs(lat) <= 90, abs(lon) <= 180,
      value.contains(".") || item.sourceBundleID == "com.apple.Maps"
    {
      part = URLQueryItem(name: "ll", value: String(value[a]) + "," + String(value[b]))
    } else {
      guard value.count >= 9, value.count <= 190,
        value.allSatisfy({
          $0.isLetter || $0.isNumber || $0.isWhitespace || "-,./'’".contains($0)
        })
      else { return nil }
      let line = value.components(separatedBy: .newlines).filter { !$0.isEmpty }.joined(
        separator: ", ")
      let named =
        line.range(
          of:
            #"(?i)^(đường|phố|đại lộ)\s+[^,]+,\s*(?:phường |p\.|quận |q\.|tp[. ]|huyện |thành phố |hà nội|hồ chí minh|đà nẵng)"#,
          options: .regularExpression) != nil
      guard
        named || street.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
      else { return nil }
      part = URLQueryItem(name: "address", value: line)
    }
    var map = URLComponents()
    map.scheme = "https"
    map.host = "maps.apple.com"
    map.path = "/"
    map.queryItems = [part]
    guard let address = map.string else { return nil }
    return LinkIdentity(address)
  }
}

extension LinkIdentity {
  private var segments: [String] { url.pathComponents.filter { $0 != "/" } }
  private func param(_ key: String) -> String? {
    URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == key }?
      .value
  }
  var clipVideoID: String? {
    guard brand == "YouTube" || host == "music.youtube.com" else { return nil }
    let parts = segments
    let id: String?
    if host == "youtu.be" {
      id = parts.first
    } else if ["shorts", "embed", "live", "v"].contains(parts.first ?? "") {
      id = parts.dropFirst().first
    } else if parts.isEmpty || parts.first == "watch" {
      id = param("v")
    } else {
      return nil
    }
    guard let id, id.utf8.count == 11,
      id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_".contains($0)) })
    else { return nil }
    return id
  }
  var accountLabel: String? {
    guard kind == .social || kind == .media || host == "linkedin.com" else { return nil }
    let path = segments
    guard let first = path.first else { return nil }
    if first == "people", brand == "Facebook", path.count >= 2 {
      let name = path[1].replacingOccurrences(of: "-", with: " ")
      if let label = Self.readable(name) { return String(label.prefix(60)) }
    }
    if first == "profile.php", let id = param("id"), !id.isEmpty, id.allSatisfy(\.isNumber) {
      return "Hồ sơ · " + id.suffix(8)
    }
    if ["c", "user", "company", "in", "groups", "channel", "pages"].contains(first), path.count > 1
    {
      if first == "groups", Self.opaque(path[1]) { return "Nhóm · " + path[1].suffix(6) }
      if first == "channel" { return "Kênh · " + path[1].suffix(8) }
      return String(path[1].prefix(60))
    }
    if first.hasPrefix("@") { return String(first.prefix(60)) }
    if kind == .social && host != "fb.watch"
      && ![
        "reel", "reels", "share", "watch", "groups", "posts", "videos", "profile.php", "p",
        "story.php", "photo.php", "permalink.php", "stories", "login", "marketplace", "events",
        "feed", "home", "search", "photo", "share.php", "sharer", "sharer.php", "l.php", "flx",
        "dialog", "explore", "direct", "accounts", "messages", "i", "intent", "r", "comments",
        "people", "pages", "hashtag", "plugins", "stories.php", "story",
      ].contains(first)
    {
      return "@" + first.prefix(60)
    }
    return nil
  }
  static func splitJob(_ label: String) -> (role: String, company: String)? {
    guard let split = label.range(of: " làm việc tại ", options: .caseInsensitive) else {
      return nil
    }
    let role = String(label[..<split.lowerBound]).replacingOccurrences(
      of: "^Tuyển\\s+", with: "", options: [.regularExpression, .caseInsensitive])
    let company = String(label[split.upperBound...]).components(separatedBy: " | ").first ?? ""
    guard !role.isEmpty, !company.isEmpty else { return nil }
    return (role, company)
  }
  var cardSubject: String {
    if host == "topcv.vn", segments.first == "brand", let last = segments.last {
      let role = (last as NSString).deletingPathExtension.replacingOccurrences(
        of: "-j[0-9]+$", with: "", options: .regularExpression)
      return role.replacingOccurrences(of: "-", with: " ").capitalized
    }
    if let accountLabel { return accountLabel }
    if brand == "YouTube", let query = param("search_query") {
      return query.replacingOccurrences(of: "+", with: " ")
    }
    return displaySubject
  }
}
