import Foundation

/// Presentation only. The pasteboard and the saved clip keep the exact original string.
extension LinkIdentity {
  static func address(_ string: String) -> URL? {
    let raw = string.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !raw.isEmpty, raw.utf8.count <= 16384, !raw.contains(where: { $0.isWhitespace }) else {
      return nil
    }
    if let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
      ["http", "https"].contains(scheme), url.host?.isEmpty == false
    {
      return url
    }
    if raw.hasPrefix("canva.link/") || raw.hasPrefix("forms.gle/"),
       let url = URL(string:"https://" + raw), ["canva.link","forms.gle"].contains(url.host) {
      return url
    }
    guard !raw.contains("://"), !raw.contains("@"), let url = URL(string: "https://" + raw),
      let host = url.host, host.contains("."), url.user == nil, url.password == nil,
      let tld = host.split(separator: ".").last,
      [
        "com", "net", "org", "edu", "gov", "io", "vn", "co", "dev", "app", "me", "ai", "uk", "de",
        "fr", "jp", "us", "tv", "xyz", "info", "ly", "be", "gl", "apple", "gg", "ca", "au",
      ].contains(tld.lowercased())
    else { return nil }
    return url
  }
  static func opaque(_ value: String) -> Bool {
    guard !value.isEmpty else { return false }
    let a = value.filter { $0.isLetter || $0.isNumber }
    if a.allSatisfy(\.isNumber) { return true }
    if UUID(uuidString: value) != nil { return true }
    if value.contains(" ") || value.contains("/") { return false }
    if value.count >= 20 && !value.contains("-") && !value.contains("_") { return true }
    return a.count >= 8 && a.filter(\.isNumber).count >= 2 && a.count + 1 >= value.count
  }
  static func readable(_ text: String) -> String? {
    let clean = PreviewText.decoded(text).trimmingCharacters(in: .whitespacesAndNewlines)
    guard (2...512).contains(clean.count), !opaque(clean), !clean.lowercased().hasPrefix("http"),
      ![
        "sign in", "login", "log in", "đăng nhập", "403 forbidden", "just a moment...",
        "access denied", "loading...", "untitled", "404 not found", "redirecting...", "apple maps",
        "google maps",
      ].contains(clean.lowercased())
    else { return nil }
    return clean
  }
  enum Kind { case mail, chat, music, media, map, developer, work, document, social, design, web }
  var kind: Kind {
    if map { return .map }
    if video { return .media }
    switch host {
    case "mail.google.com", "outlook.live.com", "outlook.office.com", "outlook.office365.com",
      "mail.yahoo.com", "mail.proton.me", "mail.zoho.com", "mail.icloud.com": return .mail
    case "chatgpt.com", "chat.openai.com", "claude.ai", "gemini.google.com", "chat.deepseek.com",
      "copilot.microsoft.com", "chat.mistral.ai", "grok.com", "chat.qwen.ai", "discord.com",
      "messenger.com", "web.whatsapp.com", "web.telegram.org", "app.slack.com", "teams.microsoft.com",
      "chat.google.com", "chat.zalo.me": return .chat
    case "online.youka.io", "youka.io", "music.apple.com", "music.youtube.com", "open.spotify.com",
      "soundcloud.com", "podcasts.apple.com":
      return .music
    case "github.com", "gitlab.com", "developer.apple.com", "stackoverflow.com", "bitbucket.org":
      return .developer
    case "topcv.vn", "jobsgo.vn", "linkedin.com", "careerbuilder.vn", "vietnamworks.com":
      return .work
    case "drive.google.com", "docs.google.com", "notion.so", "notion.site", "dropbox.com":
      return .document
    case "facebook.com", "m.facebook.com", "web.facebook.com", "mbasic.facebook.com", "fb.watch",
      "instagram.com", "x.com", "threads.net", "reddit.com":
      return .social
    case "figma.com", "canva.com", "canva.link", "dribbble.com", "behance.net": return .design
    default: return .web
    }
  }
  var brand: String {
    switch host {
    case "mail.google.com": return "Gmail"
    case "outlook.live.com", "outlook.office.com", "outlook.office365.com": return "Outlook"
    case "mail.proton.me": return "Proton Mail"
    case "chatgpt.com", "chat.openai.com": return "ChatGPT"
    case "gemini.google.com": return "Gemini"
    case "claude.ai": return "Claude"
    case "copilot.microsoft.com": return "Copilot"
    case "chat.deepseek.com": return "DeepSeek"
    case "web.whatsapp.com": return "WhatsApp"
    case "chat.zalo.me": return "Zalo"
    case "app.slack.com": return "Slack"
    case "discord.com": return "Discord"
    case "reddit.com": return "Reddit"
    case "pinterest.com": return "Pinterest"
    case "soundcloud.com": return "SoundCloud"
    case "x.com", "twitter.com": return "X"
    case "online.youka.io", "youka.io": return "Youka"
    case "topcv.vn": return "TopCV"
    case "jobsgo.vn": return "JobsGO"
    case "facebook.com", "m.facebook.com", "web.facebook.com", "mbasic.facebook.com", "fb.watch":
      return "Facebook"
    case "instagram.com": return "Instagram"
    case "linkedin.com": return "LinkedIn"
    case "youtu.be", "m.youtube.com", "youtube.com", "youtube-nocookie.com": return "YouTube"
    case "music.youtube.com": return "YouTube Music"
    case "vimeo.com", "player.vimeo.com": return "Vimeo"
    case "tiktok.com", "vm.tiktok.com", "vt.tiktok.com": return "TikTok"
    case "music.apple.com": return "Apple Music"
    case "podcasts.apple.com": return "Apple Podcasts"
    case "openstreetmap.org": return "OpenStreetMap"
    case "docs.google.com": return "Google Docs"
    case "forms.gle": return "Google Biểu mẫu"
    case "drive.google.com": return "Google Drive"
    case "github.com": return "GitHub"
    case "gitlab.com": return "GitLab"
    case "figma.com": return "Figma"
    case "canva.com", "canva.link": return "Canva"
    case "open.spotify.com": return "Spotify"
    case "apple.com": return "Apple"
    case "maps.apple", "maps.apple.com": return "Apple Maps"
    default: return map ? "Bản đồ" : host
    }
  }
  var personal: Bool {
    kind == .mail || url.pathComponents.contains("messages")
      || (kind == .chat && !(["chatgpt.com", "claude.ai", "gemini.google.com"].contains(host)
              && url.path.hasPrefix("/share/")))
      || BrowserSubject.isDocument(url)
      || host == "forms.gle" || host == "canva.link" || (host == "canva.com" && url.path.hasPrefix("/design/"))
      || host == "meet.google.com" || host.hasSuffix(".slack.com")
      || (host == "online.youka.io" && url.path.hasPrefix("/projects/"))
      || ["drive.google.com", "docs.google.com", "calendar.google.com", "icloud.com", "script.google.com", "keep.google.com", "tasks.google.com", "vids.google.com", "sheets.google.com", "slides.google.com", "forms.google.com"].contains(host)
  }
  var displaySubject: String {
    let path = url.pathComponents.filter { $0 != "/" }
    if kind == .chat {
      return path.isEmpty ? brand : (url.path.hasPrefix("/share/") ? "Hội thoại được chia sẻ" : "Cuộc trò chuyện")
    }
    if kind == .mail {
      let parts = (url.fragment?.removingPercentEncoding ?? "").split(separator: "/")
      let first = parts.first.map(String.init) ?? ""
      if first == "search", parts.count > 1 {
        return "Tìm thư · " + parts[1].replacingOccurrences(of: "+", with: " ")
      }
      if first == "label", parts.count > 1 { return "Nhãn · " + String(parts[1]) }
      if parts.count > 1 { return "Cuộc trò chuyện trên " + brand }
      let subject = [
        "inbox": "Hộp thư đến", "sent": "Thư đã gửi", "drafts": "Thư nháp",
        "starred": "Có gắn dấu sao", "spam": "Thư rác", "trash": "Thùng rác", "all": "Tất cả thư",
        "snoozed": "Đã tạm ẩn",
      ][first]
      return subject ?? "Hộp thư"
    }
    if map { return title.hasPrefix("Địa điểm ·") ? "Địa điểm trên Apple Maps" : title }
    if kind == .music && path.first == "projects" { return "Dự án " + brand }
    if kind == .developer, ["github.com", "gitlab.com"].contains(host), path.count >= 2 {
      var repo = path[0] + " / " + path[1]
      if path.count >= 4 && ["pull", "issues"].contains(path[2]) { repo += " #" + path[3] }
      if path.count >= 5 && path[2] == "blob" { repo = String(path.last!) + " · " + path[1] }
      return repo
    }
    if host == "docs.google.com" {
      return [
        "spreadsheets": "Google Trang tính", "document": "Google Tài liệu",
        "presentation": "Google Trang trình bày", "forms": "Google Biểu mẫu",
      ][path.first ?? ""] ?? brand
    }
    if host == "drive.google.com" {
      return path.contains("folders") ? "Thư mục Google Drive" : "File trên Google Drive"
    }
    if let account = accountLabel, video || kind == .social { return account }
    if clipVideoID != nil || (video && (host.contains("youtu") || Self.opaque(title))) {
      return "Video trên " + brand
    }
    if title == host { return brand }
    if let clean = Self.readable(title),
      !["edit", "u", "view", "watch", "index", "detail", "file", "projects", "d"].contains(
        clean.lowercased())
    {
      return clean
    }
    if let lead = path.first {
      let label = [
        "project": "Dự án", "projects": "Dự án", "p": "Bài viết", "post": "Bài viết",
        "posts": "Bài viết", "document": "Tài liệu", "documents": "Tài liệu", "product": "Sản phẩm",
        "products": "Sản phẩm", "album": "Album", "track": "Bài hát", "file": "File",
        "video": "Video", "share": "Nội dung chia sẻ", "design": "Thiết kế", "reel": "Video",
        "item": "Mục",
      ]["\(lead.lowercased())"]
      if let label { return label + " · " + brand }
    }
    return brand
  }
  var caption: String {
    if kind == .mail {
      let fragment = url.fragment?.split(separator: "/") ?? []
      if fragment.count > 1, let part = fragment.last, Self.opaque(String(part)) {
        return host + "  ·  …" + part.suffix(6)
      }
      return host
    }
    if !map, let raw = url.pathComponents.last, raw != "/" {
      let id =
        ["html", "htm", "php", "aspx"].contains(url.pathExtension.lowercased())
        ? (raw as NSString).deletingPathExtension : raw
      guard !id.isEmpty, Self.opaque(id) else { return detail }
      return host + "  ·  " + (id.count > 13 ? "…" + String(id.suffix(9)) : id)
    }
    return detail
  }
  func choosingTitle(custom: String?, copied: String?, fetched: String?) -> String {
    if let custom, !custom.isEmpty { return custom }
    for value in [copied, fetched].compactMap({ $0 }) {
      guard let name = Self.readable(value),
        ![host, "www." + host, brand.lowercased(), url.absoluteString.lowercased()].contains(
          name.lowercased())
      else { continue }
      if [
        "sign in", "log in", "đăng nhập", "facebook – log in", "facebook - log in",
        "facebook – đăng nhập", "you must log in", "before you continue", "checking your browser",
        "just a moment", "verify you are human", "enable javascript", "please wait",
        "this content isn't available", "nội dung này hiện không hiển thị",
      ]
      .contains(where: name.lowercased().hasPrefix) {
        continue
      }
      return name
    }
    return displaySubject
  }
}
