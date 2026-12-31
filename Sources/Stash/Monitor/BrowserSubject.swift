import AppKit
import ApplicationServices
import ScreenCaptureKit
import OSLog
import Observation

enum BrowserSubject {
  // Keep diagnostics independent of URLs, window titles and clipboard data.
  private static let log = Logger(subsystem: "vn.cp.clipboard", category: "DocumentPreview")
  static let browsers: Set<String> = [
    "com.brave.Browser", "com.apple.Safari", "com.google.Chrome", "com.microsoft.edgemac",
    "org.mozilla.firefox", "com.vivaldi.Vivaldi", "company.thebrowser.Browser", "com.operasoftware.Opera"
  ]

  static func matches(_ address: String, _ url: URL) -> Bool {
    guard let candidate = LinkIdentity.address(address), candidate.user == nil,
      candidate.password == nil else { return false }
    if candidate == url { return true }
    if let key = designKey(url) {
      guard let live = designKey(candidate) else { return false }
      // Canva editor links can omit the share token. Never equate two
      // different explicit tokens, or two different project IDs.
      let a = key.split(separator:"/"), b = live.split(separator:"/")
      guard a.prefix(2).elementsEqual(b.prefix(2)), a.count != b.count || a == b else { return false }
      guard let wanted = location(url), let actual = location(candidate) else { return false }
      return ["page","p","slide"].allSatisfy { wanted[$0] == nil || wanted[$0] == actual[$0] }
    }
    // Match provider IDs, not titles or short URL suffixes. A copied
    // location (sheet/tab/slide/range) must also match the browser.
    guard let file = googleFile(url), let live = googleFile(candidate),
          file.id == live.id, file.family == live.family || [file.family,live.family].contains("file"),
          let wanted = location(url), let actual = location(candidate) else { return false }
    return wanted.allSatisfy { actual[$0.key] == $0.value }
  }

  // Chromium sometimes reports AXDocument without the fragment.
  // A partial address alone is never enough to authorize a capture.
  private static func omitsAnchor(_ address: String, for url: URL) -> Bool {
    guard let base = LinkIdentity.address(address), googleFile(base) != nil,
          base.fragment == nil, let keys = location(base), let required = location(url),
          required.count > keys.count, matches(url.absoluteString,base) else { return false }
    return keys.allSatisfy { required[$0.key] == $0.value }
  }

  private static func location(_ url: URL) -> [String:String]? {
    guard let parts = URLComponents(url:url,resolvingAgainstBaseURL:false) else { return nil }
    let hash = URLComponents(string: "?" + (parts.percentEncodedFragment ?? "")) ?? URLComponents()
    var result = [String:String]()
    for item in (parts.queryItems ?? []) + (hash.queryItems ?? []) {
      if ["usp","authuser","ouid","rtpof","sd","utm_source","utm_medium","utm_campaign","pli"].contains(item.name) { continue }
      if item.name == "id" && driveID(url) != nil { continue }
      let value = item.value ?? ""
      if item.name == "gid" && (value.isEmpty || !value.allSatisfy(\.isNumber)) { return nil }
      if let previous = result[item.name], previous != value { return nil }
      result[item.name] = value
    }
    return result
  }

  private static func driveID(_ url: URL) -> String? {
    guard url.host == "drive.google.com", url.path == "/open",
          let ids = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.filter({ $0.name == "id" }),
          ids.count == 1, let id = ids.first?.value,
          id.range(of: #"^[a-zA-Z0-9_-]+$"#, options:.regularExpression) != nil else { return nil }
    return id
  }

  private static func googleFile(_ url: URL) -> (id:String, family:String)? {
    guard isDocument(url), ["docs.google.com","drive.google.com"].contains(url.host) else { return nil }
    if let id = driveID(url) { return (id,"file") }
    let path = url.path.split(separator:"/")
    guard let family = path.first, let pos = path.firstIndex(of:"d"), pos + 1 < path.count else { return nil }
    if family == "forms" {
      // /d/e/<public-id>/viewform and /d/<editor-id>/edit use different ID
      // namespaces. Never match a public form by the literal path segment "e".
      let published = path[pos+1] == "e"
      let idx = pos + (published ? 2 : 1)
      guard idx < path.count else { return nil }
      return (String(path[idx]),published ? "forms-public" : "forms")
    }
    return (String(path[pos+1]),String(family))
  }

  static func isSheet(_ url: URL) -> Bool {
    url.user == nil && url.password == nil && url.scheme == "https" && url.host == "docs.google.com" && url.port == nil
      && url.path.range(of: #"^/spreadsheets/(u/\d+/)?d/[a-zA-Z0-9_-]+(?:/(edit|view|preview|htmlview))?/?$"#,
                        options: .regularExpression) != nil
  }

  // Match the whole Canva design identity, including its sharing component.
  // Tracking parameters and edit/view can differ between the address and Share.
  static func designKey(_ url: URL) -> String? {
    guard ["www.canva.com", "canva.com"].contains(url.host),
          url.scheme == "https", url.port == nil, url.user == nil, url.password == nil,
          url.path.range(of: #"^/design/[a-zA-Z0-9_-]+/(?:[a-zA-Z0-9_-]+/)?(?:edit|view|watch|present)/?$"#,
                         options: .regularExpression) != nil else { return nil }
    return url.path.split(separator: "/").dropLast().joined(separator: "/")
  }

  static func isDocument(_ url: URL) -> Bool {
    if isSheet(url) || designKey(url) != nil { return true }
    guard url.scheme == "https", url.port == nil, url.user == nil, url.password == nil else { return false }
    if let host = url.host, host.hasSuffix(".sharepoint.com") || host == "onedrive.live.com" {
      return url.path.lowercased().hasSuffix("/doc.aspx") || url.path.hasPrefix("/:") ||
        (url.path == "/" && URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.contains(where:{ $0.name == "resid" }) == true)
    }
    switch url.host {
    case "express.adobe.com","new.express.adobe.com","acrobat.adobe.com","assets.adobe.com",
         "indd.adobe.com","xd.adobe.com","spark.adobe.com","creativecloud.adobe.com","documentcloud.adobe.com":
      return url.path.range(of: #"^/(?:id|view|page|published|link|file|design|assets|sp/design|sp/page|sp/libraries|express/page|public)/[^/]+(?:/.*)?$"#,options:.regularExpression) != nil
    case "miro.com","www.miro.com": return url.path.hasPrefix("/app/board/") && url.pathComponents.count >= 4
    case "lucid.app": return url.path.range(of:#"^/(?:lucidchart|lucidspark)/[A-Za-z0-9_-]+"#,options:.regularExpression) != nil
    case "www.notion.so","notion.so": return url.path.range(of:#"[0-9a-fA-F]{32}/?$"#,options:.regularExpression) != nil
    case "www.dropbox.com", "dropbox.com":
      return url.path.hasPrefix("/scl/fi/") || url.path.hasPrefix("/s/")
    case "docs.google.com":
      if url.path.range(of: #"^/forms/(?:u/\d+/)?d/e/[A-Za-z0-9_-]+/(?:viewform|preview)/?$"#,options:.regularExpression) != nil { return true }
      return url.path.range(of: #"^/(document|presentation|drawings|forms)/(u/\d+/)?d/[a-zA-Z0-9_-]+(?:/(edit|view|preview|present|embed|viewform))?/?$"#,
                            options: .regularExpression) != nil
    case "www.figma.com", "figma.com":
      return url.path.range(of: #"^/(design|board|slides|proto|file)/[A-Za-z0-9_-]+(/[^/]+)?/?$"#,
                            options: .regularExpression) != nil
    case "www.icloud.com", "icloud.com":
      return url.path.range(of: #"^/(pages|numbers|keynote)/[a-zA-Z0-9_-]{8,}(/[^/]+)?/?$"#,
                            options: .regularExpression) != nil
    case "drive.google.com":
      return driveID(url) != nil || url.path.range(of: #"^/file/(u/\d+/)?d/[a-zA-Z0-9_-]+(?:/(view|preview))?/?$"#,
                            options: .regularExpression) != nil
    default: return false
    }
  }

  static func windowName(_ title: String) -> String {
    title.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(
      of: #"(?i)\s+[-–—]\s+(?:Mức sử dụng bộ nhớ(?: cao)?|(?:High )?Memory usage)\s*[-–—:]\s*[\d.,]+\s*[KMGT]?B$"#,
      with: "", options: .regularExpression).replacingOccurrences(
      of: #"(?i)\s+[-–—|·]\s+((?:Brave(?: Browser)?|Google Chrome|Microsoft Edge)(?:\s+[-–—]\s+[^\r\n]{1,128})?|Safari|Mozilla Firefox|Vivaldi|Opera)$"#,
      with: "", options: .regularExpression)
  }

  static func sameWindowTitle(_ first: String, _ second: String) -> Bool {
    let a = windowName(first), b = windowName(second)
    guard !a.isEmpty, !b.isEmpty else { return false }
    if a == b { return true }
    // Full-screen Brave can shorten one title in the middle. PID, bounds,
    // unique window and the exact document URL are independently verified.
    let short = a.count < b.count ? a : b
    let full = a.count < b.count ? b : a
    let parts = short.components(separatedBy: "…")
    return parts.count == 2 && parts[0].count >= 6 && parts[1].count >= 4
      && full.hasPrefix(parts[0]) && full.hasSuffix(parts[1])
  }

  static func subject(_ raw: String, for link: LinkIdentity) -> String? {
    guard raw.utf8.count < 4096 else { return nil }
    var name = windowName(raw)
    let separator = #"\s+[-–—|·]\s+"#
    func removeSuffix(_ pattern: String) {
      name = name.replacingOccurrences(of: "(?i)" + separator + "(?:" + pattern + ")$",
                                       with: "", options: .regularExpression)
    }
    let product: String
    switch link.host {
    case "docs.google.com", "sheets.google.com", "slides.google.com", "drive.google.com", "forms.gle":
      product = "Google (Sheets|Trang tính|Docs|Tài liệu|Slides|Trang trình bày|Forms|Biểu mẫu|Drive)"
    case "figma.com": product = "Figma|FigJam|Figma Slides"
    case "script.google.com": product = "(Google )?Apps Script"
    case "gemini.google.com": product = "(Google )?Gemini"
    case "chatgpt.com", "chat.openai.com": product = "ChatGPT"
    case "claude.ai": product = "Claude"
    case "canva.com", "canva.link": product = "Canva"
    default: product = ""
    }
    if !product.isEmpty {
      removeSuffix(product)
      name = name.replacingOccurrences(of: "(?i)^(?:" + product + ")" + separator,
                                      with: "", options: .regularExpression)
      if name.range(of: "(?i)^(?:" + product + ")$", options: .regularExpression) != nil { return nil }
    }
    if link.host == "canva.com" || link.host == "canva.link" {
      removeSuffix("Bài thuyết trình|Presentation")
    }
    if link.host == "script.google.com" {
      removeSuffix("Project Editor|Trình chỉnh sửa dự án|Trình biên tập dự án")
    }
    guard let result = LinkIdentity.readable(name),
      result != link.productName, result != link.url.absoluteString,
      result.lowercased() != link.brand.lowercased(),
      !["google accounts", "tài khoản google", "request access", "you need access",
        "bạn cần có quyền truy cập", "google for developers"].contains(result.lowercased()),
      link.choosingTitle(custom: nil, copied: result, fetched: nil) == result
    else { return nil }
    return result
  }

  private struct Tab: Equatable {
    let title: String
    let windowTitle: String
    let verifiedDocument: Bool
    let frame: CGRect
    var region: CGRect? = nil
    var observedURL: String?
    var galleryCard: Bool { observedURL.flatMap(LinkIdentity.address).map(BrowserSubject.isGallery) == true }
    func cropURL(_ target: URL) -> URL {
      guard let observedURL, let actual = LinkIdentity.address(observedURL), BrowserSubject.isDocument(actual),
            BrowserSubject.matches(observedURL,target) else { return target }
      return actual
    }
  }

  // Use browser chrome for identity. For a verified Canva project, use only
  // accessibility geometry and the corresponding project link to locate its cover.
  private static func tab(_ pid: pid_t, url: URL, requireSelection: Bool) -> Tab? {
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.22)
    func read(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
      var value: CFTypeRef?
      guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
      return value
    }
    func element(_ key: String) -> AXUIElement? {
      guard let value = read(app, key), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
      return (value as! AXUIElement)
    }
    guard let window = element("AXFocusedWindow") ?? element("AXMainWindow") else { return nil }
    if (read(window,"AXMinimized") as? NSNumber)?.boolValue == true { return nil }
    let title = read(window, "AXTitle") as? String ?? ""
    func address(_ value: CFTypeRef?) -> String? {
      (value as? URL)?.absoluteString ?? value as? String
    }
    let thumbnail = LinkIdentity(url.absoluteString).map(documentPreview) == true
    if thumbnail, let sheets = read(window, "AXSheets") as? [AXUIElement], !sheets.isEmpty { return nil }
    if thumbnail, var focused = element("AXFocusedUIElement") {
      // Do not save a sharing panel or a browser permission dialog as a page.
      for _ in 0..<18 {
        let role = read(focused,"AXRole") as? String
        if role == "AXWindow" || role == "AXWebArea" { break }
        if role == "AXSheet" || role == "AXPopover" || role == "AXDialog" ||
          read(focused,"AXSubrole") as? String == "AXDialog" ||
          (read(focused,"AXModal") as? NSNumber)?.boolValue == true { return nil }
        guard let parent = read(focused,"AXParent"), CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
        focused = parent as! AXUIElement
      }
    }
    var actualTitle = title
    var document = address(read(window, "AXDocument"))
    if document?.isEmpty == true { document = nil }
    if let partial = document, !matches(partial,url), omitsAnchor(partial,for:url) { document = nil }
    let genericTitle = LinkIdentity(url.absoluteString).map {
      supportsLocalPreview($0) && subject(title, for: $0) == nil
    } ?? false
    if title.isEmpty || genericTitle || document == nil || title.contains("…") || title.contains("...") {
      let deadline = ProcessInfo.processInfo.systemUptime + 0.30
      var queue = [window]
      for _ in 0..<150 {
        guard let next = queue.popLast(), ProcessInfo.processInfo.systemUptime < deadline else { break }
        let role = read(next, "AXRole") as? String
        if role == "AXTabGroup" {
          // An inactive Chromium window can expose AXDocument with no AXTitle.
          // Read only the selected tab label in browser chrome.
          let tabs = (read(next, "AXTabs") ?? read(next, "AXChildren")) as? [AXUIElement] ?? []
          for tab in tabs.prefix(128) {
            guard ProcessInfo.processInfo.systemUptime < deadline else { break }
            guard (read(tab, "AXValue") as? NSNumber)?.boolValue == true
              || (read(tab, "AXSelected") as? NSNumber)?.boolValue == true else { continue }
            for key in ["AXTitle", "AXDescription"] {
              if let value = read(tab, key) as? String, !value.isEmpty {
                actualTitle = value
                break
              }
            }
            break
          }
          if document != nil && !actualTitle.isEmpty && (!genericTitle || actualTitle != title) { break }
          continue
        }
        if role == "AXWebArea" {
          if let pageURL = address(read(next, "AXURL")),
             matches(pageURL, url) || (!requireSelection && designKey(url) != nil && LinkIdentity.address(pageURL).map(isGallery) == true) {
            if let current = document, current != pageURL && !matches(current, url) { return nil }
            document = pageURL
            if let full = read(next, "AXTitle") as? String, !full.isEmpty {
              actualTitle = full
            }
            break
          }
          continue
        }
        guard ["AXWindow","AXGroup","AXSplitGroup","AXScrollArea","AXTabGroup","AXUnknown","AXLayoutArea","AXSplitterGroup"].contains(role),
          let children = read(next, "AXChildren") as? [AXUIElement] else { continue }
        // Chromium embeds the web view behind its toolbar. Prefer content
        // containers over controls, and never descend into page inputs.
        queue.append(contentsOf: children.prefix(48))
        if role == "AXScrollArea" || role == "AXWindow",
           let content = read(next, "AXContents") as? [AXUIElement] {
          queue.append(contentsOf:content.prefix(4))
        }
      }
    }
    let gallery = !requireSelection && designKey(url) != nil && document.flatMap(LinkIdentity.address).map(isGallery) == true
    if let document, !gallery {
      guard matches(document, url) else { return nil }
    }
    if requireSelection && document == nil { return nil }
    if document == nil || requireSelection {
      guard let field = element("AXFocusedUIElement"), read(field, "AXRole") as? String == "AXTextField",
        let selected = read(field, "AXSelectedText") as? String, matches(selected, url),
        let value = read(field, "AXValue") as? String, matches(value, url) else { return nil }
      // An input inside the page may itself contain a selected URL.
      var parent = field
      var inChrome = false
      for _ in 0..<14 {
        guard let node = read(parent, "AXParent"), CFGetTypeID(node) == AXUIElementGetTypeID() else { break }
        parent = node as! AXUIElement
        if CFEqual(parent, window) { inChrome = true; break }
        if read(parent, "AXRole") as? String == "AXWebArea" { break }
      }
      guard inChrome else { return nil }
    }
    guard !actualTitle.isEmpty, (read(window, "AXTitle") as? String ?? "") == title,
      let active = element("AXFocusedWindow") ?? element("AXMainWindow"), CFEqual(active, window)
    else { return nil }
    if let last = address(read(window, "AXDocument")), !last.isEmpty,
       gallery ? last != document : (!matches(last, url) && !omitsAnchor(last,for:url)) { return nil }
    var point = CGPoint.zero
    var size = CGSize.zero
    if let p = read(window, "AXPosition"), CFGetTypeID(p) == AXValueGetTypeID(),
      let s = read(window, "AXSize"), CFGetTypeID(s) == AXValueGetTypeID() {
      _ = AXValueGetValue(p as! AXValue, .cgPoint, &point)
      _ = AXValueGetValue(s as! AXValue, .cgSize, &size)
    }
    let frame = CGRect(origin: point, size: size)
    let caption = windowName(title.isEmpty ? actualTitle : title)
    if designKey(url) != nil, document != nil {
      if let found = designRegion(window, frame: frame, target: url, gallery: gallery, read: read) {
        return Tab(title: gallery ? found.name : windowName(actualTitle), windowTitle: caption,
                   verifiedDocument: true, frame: frame, region: found.crop, observedURL: document)
      }
      if gallery { return nil }
    }
    return Tab(title: windowName(actualTitle), windowTitle: caption,
               verifiedDocument: document != nil, frame: frame, observedURL: document)
  }

  private static func isGallery(_ url: URL) -> Bool {
    url.scheme == "https" && ["www.canva.com","canva.com"].contains(url.host) &&
      url.user == nil && url.password == nil && url.port == nil &&
      url.path.range(of: #"^/(?:[a-z]{2}(?:[-_][a-z]{2})?/)?(?:(?:projects|folder|folders|search|home|recent|all-designs)(?:/.*)?)?$"#, options:[.caseInsensitive,.regularExpression]) != nil
  }

  // Each project exposes its entire card as a link and the cover as a
  // sibling. Keep the crop within that exact card even after gallery reflow.
  static func coverBounds(card: CGRect, siblings: [CGRect], safe: CGRect) -> CGRect? {
    guard card.width >= 68, card.height >= 35, card.width < safe.width * 0.65 else { return nil }
    let covers = siblings.filter { rect in
      abs(rect.minX-card.minX) <= 3 && abs(rect.minY-card.minY) <= 3 &&
      rect.width >= card.width*0.8 && rect.height >= 34 && rect.height < card.height-6 &&
      card.insetBy(dx:-3,dy:-3).contains(rect)
    }
    let target = covers.max { $0.height < $1.height } ?? card
    let crop = target.intersection(card).insetBy(dx:2,dy:2)
    guard safe.contains(crop), crop.width >= 60, crop.height >= 30 else { return nil }
    return crop
  }

  private static func galleryCover(_ window: AXUIElement, frame: CGRect, target: URL,
      read: (AXUIElement,String) -> CFTypeRef?) -> (crop: CGRect, name: String)? {
    let deadline = ProcessInfo.processInfo.systemUptime + 0.90
    let safe = CGRect(x:0,y:118,width:frame.width,height:frame.height-118)
    func address(_ e: AXUIElement) -> URL? {
      let raw = read(e,"AXURL")
      return raw as? URL ?? (raw as? String).flatMap(LinkIdentity.address)
    }
    func rect(_ e: AXUIElement) -> CGRect? {
      var point = CGPoint.zero, size = CGSize.zero
      guard let p = read(e,"AXPosition"), let s = read(e,"AXSize"),
            CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID(),
            AXValueGetValue(p as! AXValue,.cgPoint,&point), AXValueGetValue(s as! AXValue,.cgSize,&size)
      else { return nil }
      return CGRect(origin:point,size:size).offsetBy(dx:-frame.minX,dy:-frame.minY)
    }
    func cover(_ e: AXUIElement) -> (CGRect,String)? {
      guard let link = address(e), matches(link.absoluteString,target),
            let card = rect(e), let parent = read(e,"AXParent"),
            CFGetTypeID(parent) == AXUIElementGetTypeID() else { return nil }
      let peers = read(parent as! AXUIElement,"AXChildren") as? [AXUIElement] ?? []
      let siblings = peers.prefix(16).filter { read($0,"AXRole") as? String == "AXGroup" }.compactMap(rect)
      guard let crop = coverBounds(card:card,siblings:siblings,safe:safe) else { return nil }
      let name = [read(e,"AXDescription"),read(e,"AXTitle")].compactMap { $0 as? String }.first { !$0.isEmpty }
      return (crop,name ?? "Canva")
    }
    // Prefer the browser's link index. For Chromium's nested galleries,
    // breadth-first traversal reaches card links before their many controls.
    var queue = [(window,false)]
    var index = 0
    while index < queue.count && index < 8192 {
      guard !Task.isCancelled,ProcessInfo.processInfo.systemUptime < deadline else { return nil }
      let (node,inside) = queue[index]
      index += 1
      guard let role = read(node,"AXRole") as? String else { continue }
      let web = role == "AXWebArea"
      if web {
        guard !inside, let url = address(node), isGallery(url) else { continue }
        if let links = read(node,"AXLinkUIElements") as? [AXUIElement] {
          for link in links.prefix(512) {
            guard !Task.isCancelled,ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            if let found = cover(link) { return found }
          }
        }
      }
      if inside && role == "AXLink" {
        if let found = cover(node) { return found }
        continue
      }
      guard !["AXStaticText","AXTextField","AXTextArea","AXImage","AXToolbar","AXTabGroup","AXButton","AXLink"].contains(role),
           queue.count < 8192, let children = read(node,"AXChildren") as? [AXUIElement] else { continue }
      queue.append(contentsOf:children.prefix(min(512,8192-queue.count)).map { ($0,inside || web) })
    }
    return nil
  }

  private static func designRegion(_ window: AXUIElement, frame: CGRect, target: URL, gallery: Bool,
      read: (AXUIElement,String) -> CFTypeRef?) -> (crop: CGRect, name: String)? {
    if gallery { return galleryCover(window,frame:frame,target:target,read:read) }
    let deadline = ProcessInfo.processInfo.systemUptime + 0.36
    let safe = CGRect(x: 0, y: 118, width: frame.width, height: frame.height - 118)
    var stack = [(window, false)]
    var fallback: CGRect?
    for _ in 0..<640 {
      guard !Task.isCancelled, ProcessInfo.processInfo.systemUptime < deadline,
            let (node, inside) = stack.popLast() else { break }
      guard let role = read(node,"AXRole") as? String else { continue }
      let web = role == "AXWebArea"
      if web {
        guard !inside, let raw = read(node,"AXURL"),
              let location = (raw as? URL) ?? (raw as? String).flatMap(LinkIdentity.address),
              matches(location.absoluteString, target) else { continue }
      }
      if inside && (role == "AXGroup" || role == "AXButton") {
        let label = (read(node,"AXDescription") as? String).flatMap { $0.isEmpty ? nil : $0 }
          ?? read(node,"AXTitle") as? String ?? ""
        let page = label.range(of: #"(?i)^(trang|page) [0-9]+$"#, options: .regularExpression) != nil
        if page {
          var point = CGPoint.zero, size = CGSize.zero
          if let p = read(node,"AXPosition"), let s = read(node,"AXSize"),
             CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID(),
             AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size) {
            let rect = CGRect(origin:point,size:size).offsetBy(dx:-frame.minX,dy:-frame.minY)
            if safe.contains(rect), size.width >= 68, size.height >= 35 {
              let first = label.hasSuffix(" 1")
              if first && role == "AXGroup" && size.width > 200 { return (rect,label) }
              if first || fallback == nil { fallback = rect }
            }
          }
        }
      }
      guard !["AXStaticText","AXTextField","AXTextArea","AXImage","AXToolbar","AXTabGroup","AXButton","AXLink"].contains(role),
            let children = read(node,"AXChildren") as? [AXUIElement] else { continue }
      stack.append(contentsOf: children.prefix(100).reversed().map { ($0, inside || web) })
    }
    return fallback.map { ($0,"") }
  }

  static func documentPreview(_ link: LinkIdentity) -> Bool {
    if isDocument(link.url) || needsResolution(link.url) { return true }
    // Signed links are ineligible for network metadata. They can still be
    // previewed locally when the *exact* document URL is in the source tab.
    guard link.url.scheme == "https", link.url.port == nil, link.url.user == nil,
          link.url.password == nil else { return false }
    if link.documentExtension != nil {
      // Preserve direct PDF rendering. Other formats can use the visible
      // viewer if the public download fails or requires a signed session.
      return !link.permitsLoading || link.documentExtension != "pdf"
    }
    let components = link.url.path.split(separator:"/")
    if components.count >= 2 && components.dropLast().contains(where: {
      ["document","documents","design","file","files","presentation","spreadsheets","workbook","whiteboard","prototype"].contains($0)
    }) { return true }
    if ["psd","ai","indd","xd","sketch","fig","epub","dwg","odg","docm","xlsm","pptm","md"].contains(link.url.pathExtension.lowercased()) {
      return true
    }
    switch link.url.host {
    case "docs.google.com":
      return ["/spreadsheets/","/document/","/presentation/","/forms/","/drawings/"].contains(where: link.url.path.hasPrefix)
        && link.url.path.contains("/d/")
    case "www.canva.com","canva.com": return link.url.path.hasPrefix("/design/") && link.url.pathComponents.count >= 3
    default: return false
    }
  }

  static func supportsLocalPreview(_ link: LinkIdentity) -> Bool {
    documentPreview(link) || (link.host == "script.google.com" && link.url.path.contains("/projects/"))
      || (link.host == "gemini.google.com" && link.url.path.contains("/app/"))
  }

  enum Permission {
    case title, image
    var label: String {
      self == .title ? "Cần Trợ năng để đọc tên tab" : "Chưa có ảnh tài liệu"
    }
    @MainActor func request() {
      #if !MAS
      if self == .title, PasteService.ensureAccessibility(prompt: true) { return }
      if self == .image, BrowserSubject.requestDocumentPreview() { return }
      let pane = self == .title ? "Privacy_Accessibility" : "Privacy_ScreenCapture"
      if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane) {
        NSWorkspace.shared.open(url)
      }
      #endif
    }
  }

  @MainActor static func missingPermission(_ link: LinkIdentity, named: Bool) -> Permission? {
    guard supportsLocalPreview(link) else { return nil }
    let document = documentPreview(link)
    if !named && !AXIsProcessTrusted() { return .title }
    if document && screen.deniedAt != nil { return .image }
    return nil
  }

  // The preference records consent to ask macOS, never permission itself.
  // A rejected request must not poison all future copies in this process.
  @Observable @MainActor final class ScreenState {
    private(set) var deniedAt: TimeInterval?
    func denied(now: TimeInterval) { deniedAt = now }
    func verified() { if deniedAt != nil { deniedAt = nil } }
    func mayAttempt(preflight: Bool, requested: Bool, now: TimeInterval) -> Bool {
      guard preflight || requested else { return false }
      guard let last = deniedAt else { return true }
      return now < last || now-last >= (preflight ? 1 : 12)
    }
  }
  @MainActor static let screen = ScreenState()
  @MainActor static var previewNote: String {
    if screen.deniedAt != nil {
      return CGPreflightScreenCaptureAccess() ? "Hãy mở lại Sixtwo Stash để cập nhật quyền" : "macOS chưa cho Sixtwo Stash ghi màn hình"
    }
    return "Chưa có ảnh tài liệu"
  }

  @MainActor @discardableResult static func requestDocumentPreview() -> Bool {
    screen.verified()
    UserDefaults.standard.set(true, forKey: "documentPreviewRequested")
    return CGRequestScreenCaptureAccess()
  }

  @MainActor private static func canTryPreview() -> Bool {
    let prefs = UserDefaults.standard
    let requested = prefs.bool(forKey: "documentPreviewRequested")
      || prefs.object(forKey: "documentPreviewGranted") != nil
    return screen.mayAttempt(preflight:CGPreflightScreenCaptureAccess(),requested:requested,
                             now:ProcessInfo.processInfo.systemUptime)
  }

  @MainActor private static func windowsForPreview() async -> [SCWindow]? {
    guard !Task.isCancelled, canTryPreview() else { return nil }
    do {
      let windows = try await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:false).windows
      screen.verified()
      return windows
    } catch {
      let code = (error as NSError).code
      if code == -3801 { screen.denied(now:ProcessInfo.processInfo.systemUptime) }
      log.notice("Preview window list unavailable, code \(code, privacy: .public)")
      return nil
    }
  }
  @MainActor private static var pending: Task<Void, Never>?

  @MainActor static func enrich(_ item: ClipItem) {
    pending?.cancel()
    pending = nil
    guard item.type == .link, let text = item.text, let link = LinkIdentity(text) else { return }
    let bundle = item.sourceBundleID ?? ""
    let local = supportsLocalPreview(link)
    let document = documentPreview(link)
    let direct = browsers.contains(bundle)
    // The foreground process can change before the 180 ms clipboard poll. For a
    // Google URL without reliable attribution, require a matching document AND
    // a selected browser address. Never use a name based on the host alone.
    let fallback = !direct && local
    guard direct || fallback else { return }
    let store = ClipboardStore.shared
    pending = Task {
      @MainActor func current() -> Bool {
        !Task.isCancelled && store.isCurrentLink(item)
      }
      guard current() else { return }
      // On a Mac with per-app access the global trust check may be false.
      // Query the authorized browser itself. macOS enforces its own AX access.
      guard local || AXIsProcessTrusted() else { return }
      let candidates = direct ? [bundle] : Array(browsers)
      let apps = candidates.filter { !Settings.shared.isIgnoringSourceApp($0) }
        .flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
        .filter { !$0.isTerminated && !$0.isHidden }
      guard let app = apps.first(where: { $0.isActive }) ?? (apps.count == 1 ? apps.first : nil)
      else { return }
      let pid = app.processIdentifier
      var target = link.url
      if needsResolution(link.url) {
        guard direct, let resolved = await ShortDesign.resolve(link.url), current() else { return }
        target = resolved
      }
      let verifiedTarget = target
      func readTab() async -> Tab? {
        await Task.detached(priority: .userInitiated) {
          Self.tab(pid, url: verifiedTarget, requireSelection: fallback)
        }.value
      }
      for delay in (document ? [0, 140, 380, 880, 1550, 2800, 4200] : [0, 100, 280, 550]) {
        if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
        guard current(), !app.isTerminated else { return }
        guard let tab = await readTab() else {
          if local { log.info("Tab verification pending") }
          continue
        }
        guard current() else { return }
        if document && SubjectPreview.blocked(tab.title) { continue }
        if let name = subject(tab.title, for: link) {
          if local { log.info("Validated tab title") }
          guard store.applyBrowserTitle(name, to: item) else { return }
        } else {
          if local { log.info("No usable tab title") }
          // A copied document can have a generic tab name. Never accept a
          // sign-in or access-denied page as a document thumbnail.
          guard document, tab.verifiedDocument, !SubjectPreview.blocked(tab.title) else { continue }
        }
        guard document else { return }
        guard tab.verifiedDocument, previewRect(tab.frame.size) != nil else {
          log.info("Waiting for verified document bounds")
          continue
        }
        guard let windows = await windowsForPreview() else {
          if !canTryPreview() { return }
          continue
        }
        guard current() else { return }
        let matches = windows.filter { isWindow($0, pid: pid, tab: tab) }
        guard matches.count == 1, let window = matches.first else {
          let owned = windows.filter { $0.owningApplication?.processID == pid && $0.windowLayer == 0 }
          let framed = owned.filter { sameFrame($0.frame, tab.frame) }
          log.info("Window match failed. Browser windows \(owned.count, privacy: .public), bounds \(framed.count, privacy: .public), matches \(matches.count, privacy: .public)")
          continue
        }
        guard current(), await readTab() == tab, current(),
              let image = await snapshot(SCContentFilter(desktopIndependentWindow: window), size: window.frame.size, url: tab.cropURL(verifiedTarget), region: tab.region, exactCrop: tab.galleryCard),
              current(), await readTab() == tab, current() else {
          log.info("Document preview discarded or tab changed")
          continue
        }
        log.info("Document thumbnail ready")
        ClipboardArtwork.store(image, for: link.previewKey)
        // A repeat copy can move the existing card to the front and reuse its UUID.
        if let active = store.history.first, current() {
          await store.saveDocumentArtwork(image, for:active, key:link.previewKey)
        }
        return
      }
    }
  }

  static func sameFrame(_ actual: CGRect, _ expected: CGRect) -> Bool {
    abs(actual.minX - expected.minX) <= 2 && abs(actual.minY - expected.minY) <= 2
      && abs(actual.width - expected.width) <= 2 && abs(actual.height - expected.height) <= 2
  }

  private static func isWindow(_ window: SCWindow, pid: pid_t, tab: Tab) -> Bool {
    guard window.owningApplication?.processID == pid, window.windowLayer == 0,
          sameFrame(window.frame, tab.frame), let name = window.title else { return false }
    return sameWindowTitle(name, tab.windowTitle) || sameWindowTitle(name, tab.title)
  }

  // Use a window-local rectangle, excluding address bar, tabs, sidebar and scroll bars.
  static func previewRect(_ size: CGSize) -> CGRect? {
    guard size.width.isFinite, size.height.isFinite, size.width >= 480, size.height >= 420 else { return nil }
    let width = min(size.width - 68, (size.height - 280) * 1.74)
    return CGRect(x: 12, y: 250, width: floor(width), height: floor(width / 1.74))
  }

  static func isShortForm(_ url: URL) -> Bool {
    guard url.scheme == "https", url.host == "forms.gle", url.port == nil, url.user == nil, url.password == nil,
          url.fragment == nil, url.query == nil else { return false }
    return url.path.range(of:#"^/[a-zA-Z0-9_-]{4,96}/?$"#,options:.regularExpression) != nil
  }

  static func needsResolution(_ url: URL) -> Bool { isShortForm(url) || isShortDesign(url) }

  static func isShortDesign(_ url: URL) -> Bool {
    guard url.scheme == "https", url.host == "canva.link", url.user == nil, url.password == nil,
          url.port == nil, url.fragment == nil,
          (URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems ?? []).allSatisfy({ $0.name.hasPrefix("utm_") }) else { return false }
    return
      url.path.range(of: #"^/[a-zA-Z0-9_-]{4,96}/?$"#, options: .regularExpression) != nil
  }

  static func documentRect(_ size: CGSize, url: URL) -> CGRect? {
    guard let sheet = previewRect(size) else { return nil }
    if isSheet(url) || url.path.hasPrefix("/numbers/") { return sheet }
    if designKey(url) != nil || ["/presentation/", "/slides/", "/keynote/"].contains(where: url.path.hasPrefix) {
      let canva = designKey(url) != nil
      let left = canva ? 78.0 : min(220, size.width * 0.19)
      let top = canva ? 182.0 : 218.0
      let space = CGRect(x:left,y:top,width:size.width-left-38,height:size.height-top-(canva ? 128 : 76))
      let width = min(space.width, space.height * 16/9)
      return CGRect(x:space.midX - width/2,y:space.midY-width*9/32,width:width,height:width*9/16).integral
    }
    // Preview the top of a portrait document like a Finder card. Trim the
    // empty margins on a wide display without stretching the page.
    if url.host == "docs.google.com" && url.path.hasPrefix("/forms/") {
      let width = min(770,size.width * 0.80,(size.height-224)*1.65)
      return CGRect(x:(size.width-width)/2,y:184,width:width,height:width/1.65).integral
    }
    if url.path.hasPrefix("/document/") || url.path.hasPrefix("/pages/") {
      let width = min(820, size.width * 0.77, (size.height-274)*1.72)
      return CGRect(x:(size.width-width)/2,y:252,width:width,height:width/1.72).integral
    }
    return CGRect(x:size.width*0.16, y:215, width:size.width*0.68, height:size.height-235).integral
  }

  private static func snapshot(_ filter: SCContentFilter, size: CGSize, url: URL, region: CGRect?, exactCrop: Bool = false) async -> CGImage? {
    guard !Task.isCancelled, let crop = region ?? documentRect(size, url: url),
          CGRect(origin: .zero, size:size).contains(crop), crop.minY >= 115, crop.width >= 60, crop.height >= 30 else { return nil }
    let config = SCStreamConfiguration()
    // Desktop-independent windows can ignore sourceRect. Never pass a raw
    // capture to the cache. Crop in window points and copy just the result.
    let ratio = min(2, 1920 / max(size.width, size.height))
    config.width = max(1, Int((size.width * ratio).rounded()))
    config.height = max(1, Int((size.height * ratio).rounded()))
    config.showsCursor = false
    config.includeChildWindows = false
    config.ignoreShadowsSingleWindow = true
    do {
      let window = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
      guard !Task.isCancelled else { return nil }
      let refined = exactCrop ? crop : DocumentCanvas.refine(window, size:size, url:url, region:region, fallback:crop)
      return thumbnail(window, size:size, crop:refined)
    } catch {
      let code = (error as NSError).code
      if code == -3801 { await screen.denied(now:ProcessInfo.processInfo.systemUptime) }
      log.notice("Document capture unavailable, code \(code, privacy: .public)")
      return nil
    }
  }

  static func thumbnail(_ window: CGImage, size: CGSize, crop: CGRect) -> CGImage? {
    guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
          CGRect(origin:.zero, size:size).contains(crop), crop.minY >= 115,
          crop.width >= 60, crop.height >= 30 else { return nil }
    let sx = CGFloat(window.width) / size.width, sy = CGFloat(window.height) / size.height
    guard abs(sx/sy - 1) < 0.015 else { return nil }
    let rect = CGRect(x:ceil(crop.minX*sx), y:ceil(crop.minY*sy),
                      width:floor(crop.maxX*sx)-ceil(crop.minX*sx),
                      height:floor(crop.maxY*sy)-ceil(crop.minY*sy))
    guard let pixels = window.cropping(to:rect) else { return nil }
    let scale = min(1,820 / max(rect.width,rect.height))
    let width = Int((rect.width * scale).rounded()), height = Int((rect.height * scale).rounded())
    guard width > 0, height > 0, let context = CGContext(data:nil,width:width,height:height,
        bitsPerComponent:8, bytesPerRow:0, space:CGColorSpaceCreateDeviceRGB(),
        bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    context.interpolationQuality = .high
    context.draw(pixels, in:CGRect(x:0,y:0,width:width,height:height))
    return context.makeImage()
  }

  // Revisit missing thumbnails on demand. Recovery is local only. Never
  // resolve an old private short link on the network while scrolling history.
  @MainActor private static var repairing = Set<UUID>()
  @MainActor static func repair(_ id: UUID, link: LinkIdentity) async {
    let store = ClipboardStore.shared
    guard PreviewGate.shared.open, documentPreview(link),
          let item = store.item(withID:id), let bundle = item.sourceBundleID,
          browsers.contains(bundle), !Settings.shared.isIgnoringSourceApp(bundle),
          item.mediaID == nil, item.text.flatMap(LinkIdentity.init)?.url == link.url,
          repairing.insert(id).inserted else { return }
    defer { repairing.remove(id) }
    func valid() -> Bool {
      guard PreviewGate.shared.open, !Task.isCancelled, let existing = store.item(withID:id) else { return false }
      return existing.text == item.text && existing.createdAt == item.createdAt && existing.mediaID == nil &&
        !Settings.shared.isIgnoringSourceApp(bundle) && ClipboardArtwork.cached(link.previewKey) == nil
    }
    try? await Task.sleep(for:.milliseconds(260))
    guard valid() else { return }
    // Reuse an already verified local image for another spelling of the same address.
    let target = needsResolution(link.url) ? ShortDesign.cached(link.url) : link.url
    for old in store.history.prefix(250) {
      guard old.type == .link, old.sourceBundleID == bundle, let media = old.mediaID,
            let other = old.text.flatMap(LinkIdentity.init) else { continue }
      let source = ShortDesign.cached(other.url) ?? other.url
      guard matches(source.absoluteString,target ?? link.url),
            matches((target ?? link.url).absoluteString,source) else { continue }
      let key = other.previewKey
      let saved = await Task.detached(priority:.utility) { DocumentArtwork.read(media,for:key) }.value
      guard valid() else { return }
      if let saved {
        ClipboardArtwork.store(saved, for:link.previewKey)
        await store.saveDocumentArtwork(saved,for:item,key:link.previewKey)
        return
      }
    }
    guard valid(), canTryPreview(),
          let target,
          let app = NSRunningApplication.runningApplications(withBundleIdentifier:bundle).first(where:{ !$0.isHidden && !$0.isTerminated })
    else { return }
    let pid = app.processIdentifier
    func read() async -> Tab? {
      await Task.detached(priority:.utility) { tab(pid,url:target,requireSelection:false) }.value
    }
    guard let identity = await read(), identity.verifiedDocument, !SubjectPreview.blocked(identity.title), valid(),
          let windows = await windowsForPreview() else { return }
    let candidates = windows.filter { isWindow($0,pid:pid,tab:identity) }
    guard candidates.count == 1, let window = candidates.first, valid(),
          await read() == identity, valid(),
          let image = await snapshot(SCContentFilter(desktopIndependentWindow:window),size:window.frame.size,url:identity.cropURL(target),region:identity.region,exactCrop:identity.galleryCard),
          await read() == identity, valid() else { return }
    if let name = subject(identity.title,for:link) { store.updatePickedTitle(name,item:item) }
    ClipboardArtwork.store(image,for:link.previewKey)
    await store.saveDocumentArtwork(image,for:item,key:link.previewKey)
  }
}
