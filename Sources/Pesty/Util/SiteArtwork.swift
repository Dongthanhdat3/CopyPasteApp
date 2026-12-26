import AppKit

extension LinkIdentity {
  // Cache a group's public cover across mobile, desktop and referral links.
  // A specific post, discussion or signed URL must retain its own identity.
  var groupCoverURL: URL? {
    guard ["facebook.com", "m.facebook.com", "web.facebook.com", "mbasic.facebook.com"].contains(host),
      url.scheme == "https", url.port == nil, permitsLoading,
      let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
      parts.queryItems?.allSatisfy({
        let name = $0.name.lowercased()
        return ["fbclid", "mibextid", "ref", "refid", "locale", "refsrc"].contains(name)
          || name.hasPrefix("utm_")
      }) ?? true
    else { return nil }
    let path = parts.percentEncodedPath.split(separator: "/")
    guard path.count == 2, path[0] == "groups", path[1].count <= 128,
      path[1].first?.isLetter == true || path[1].first?.isNumber == true,
      path[1].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }),
      !["feed", "discover", "joins", "create", "notifications", "search", "categories"].contains(path[1])
    else { return nil }
    return URL(string: "https://www.facebook.com/groups/\(path[1])/")
  }

  var previewKey: URL { groupCoverURL ?? url }

  // Exact origin matches only. Private documents and threads need no web request.
  var productName: String? {
    switch bundledArtwork {
    case "apps-script.png": return "Google Apps Script"
    case "sheets.svg": return "Google Sheets · Trang tính"
    case "slides.svg": return "Google Slides · Trang trình bày"
    case "docs.svg": return "Google Docs · Tài liệu"
    case "forms.svg": return "Google Forms · Biểu mẫu"
    case "meet.svg": return "Google Meet"
    case "calendar.svg": return "Google Calendar"
    case "keep.svg": return "Google Keep"
    case "translate.svg": return "Google Dịch"
    case "sites.svg": return "Google Sites"
    case "tasks.svg": return "Google Tasks"
    case "vids.svg": return "Google Vids"
    default: return nil
    }
  }

  var bundledArtwork: String? {
    if host == "facebook.com", url.path.hasPrefix("/messages/") { return "messenger.ico" }
    switch host {
    case "script.google.com": return "apps-script.png"
    case "translate.google.com", "translate.google.com.vn": return "translate.svg"
    case "google.com", "google.com.vn": return map ? "maps.png" : "google.png"
    case "maps.google.com", "maps.google.com.vn": return "maps.png"
    case "sites.google.com": return "sites.svg"
    case "tasks.google.com": return "tasks.svg"
    case "vids.google.com": return "vids.svg"
    case "sheets.google.com": return "sheets.svg"
    case "slides.google.com": return "slides.svg"
    case "forms.google.com", "forms.gle": return "forms.svg"
    case "gemini.google.com": return "gemini-og.png"
    case "chatgpt.com", "chat.openai.com": return "chatgpt.png"
    case "claude.ai": return "claude.ico"
    case "copilot.microsoft.com": return "copilot.ico"
    case "chat.deepseek.com": return "deepseek.png"
    case "discord.com": return "discord.ico"
    case "chat.zalo.me": return "zalo.png"
    case "web.whatsapp.com": return "whatsapp.svg"
    case "messenger.com": return "messenger.ico"
    case "outlook.live.com", "outlook.office.com", "outlook.office365.com": return "outlook.svg"
    case "web.telegram.org": return "telegram.ico"
    case "app.slack.com": return "slack.ico"
    case "mail.google.com": return "gmail.svg"
    case "drive.google.com": return "drive.svg"
    case "calendar.google.com": return "calendar.svg"
    case "meet.google.com": return "meet.svg"
    case "chat.google.com": return "chat.svg"
    case "keep.google.com": return "keep.svg"
    case "docs.google.com":
      switch url.pathComponents.dropFirst().first {
      case "spreadsheets": return "sheets.svg"
      case "presentation": return "slides.svg"
      case "forms": return "forms.svg"
      default: return "docs.svg"
      }
    case "github.com": return "github.ico"
    case "open.spotify.com": return "spotify.png"
    case "youtube.com", "m.youtube.com", "youtu.be", "youtube-nocookie.com": return "youtube.png"
    case "facebook.com", "m.facebook.com", "web.facebook.com", "mbasic.facebook.com", "fb.watch":
      return "facebook.png"
    default: return host.hasSuffix(".slack.com") ? "slack.ico" : nil
    }
  }
}

@MainActor enum SiteArtwork {
  private static var images = [String: NSImage]()
  static func image(_ name: String) -> NSImage? {
    if let hit = images[name] { return hit }
    #if SWIFT_PACKAGE
      let bundle = Bundle.module
    #else
      let bundle = Bundle.main
    #endif
    guard let url = bundle.url(forResource: name, withExtension: nil, subdirectory: "SiteIcons"),
      let image = NSImage(contentsOf: url), image.isValid
    else { return name == "facebook.png" ? image("facebook.ico") : nil }
    images[name] = image
    return image
  }
}
