import AppKit
import ApplicationServices
import ScreenCaptureKit
import OSLog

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
    if let key = designKey(url) { return designKey(candidate) == key }
    // "Copy link" in Google editors often omits the selected tab or slide.
    // Permit only a whole-file sharing URL for that exact resource.
    if let key = googleFile(url), key == googleFile(candidate),
       url.fragment == nil, ["usp=sharing", "usp=drive_link", "usp=share_link"].contains(url.query) {
      return true
    }
    // Sheets repeats gid in the query and fragment. Some browser APIs omit one.
    guard isSheet(candidate), isSheet(url) else { return false }
    func sheetKey(_ value: URL) -> String? {
      guard var parts = URLComponents(url: value, resolvingAgainstBaseURL: false) else { return nil }
      let query = parts.queryItems ?? []
      var fragment = URLComponents()
      fragment.query = parts.fragment
      let anchors = fragment.queryItems ?? []
      let ids = (query + anchors).filter { $0.name == "gid" }.map { $0.value ?? "" }
      guard let id = ids.first, !id.isEmpty, id.allSatisfy(\.isNumber),
        ids.allSatisfy({ $0 == id }) else { return nil }
      parts.queryItems = query.filter { $0.name != "gid" } + [URLQueryItem(name: "gid", value: id)]
      let rest = anchors.filter { $0.name != "gid" }
      fragment.queryItems = rest.isEmpty ? nil : rest
      parts.fragment = fragment.query
      return parts.string
    }
    guard let key = sheetKey(url) else { return false }
    return sheetKey(candidate) == key
  }

  private static func googleFile(_ url: URL) -> String? {
    guard isDocument(url), let host = url.host, ["docs.google.com","drive.google.com"].contains(host) else { return nil }
    let path = url.path.split(separator:"/")
    guard let family = path.first, let pos = path.firstIndex(of:"d"), pos + 1 < path.count else { return nil }
    return [host,String(family),String(path[pos+1])].joined(separator:"/")
  }

  static func isSheet(_ url: URL) -> Bool {
    url.user == nil && url.password == nil && url.scheme == "https" && url.host == "docs.google.com" && url.port == nil
      && url.path.range(of: #"^/spreadsheets/(u/\d+/)?d/[\w-]+/(edit|view|preview)$"#,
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
    switch url.host {
    case "docs.google.com":
      return url.path.range(of: #"^/(document|presentation|drawings|forms)/(u/\d+/)?d/[a-zA-Z0-9_-]+/(edit|view|preview|present|embed)$"#,
                            options: .regularExpression) != nil
    case "www.figma.com", "figma.com":
      return url.path.range(of: #"^/(design|board|slides|proto|file)/[A-Za-z0-9_-]+(/[^/]+)?/?$"#,
                            options: .regularExpression) != nil
    case "www.icloud.com", "icloud.com":
      return url.path.range(of: #"^/(pages|numbers|keynote)/[a-zA-Z0-9_-]{8,}(/[^/]+)?/?$"#,
                            options: .regularExpression) != nil
    case "drive.google.com":
      return url.path.range(of: #"^/file/(u/\d+/)?d/[\w-]+/(view|preview)$"#,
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
    case "docs.google.com", "sheets.google.com", "slides.google.com", "drive.google.com":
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
    var actualTitle = title
    var document = address(read(window, "AXDocument"))
    if document?.isEmpty == true { document = nil }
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
          if let pageURL = address(read(next, "AXURL")), matches(pageURL, url) {
            if let current = document, !matches(current, url) { return nil }
            document = pageURL
            if let full = read(next, "AXTitle") as? String, !full.isEmpty {
              actualTitle = full
            }
            break
          }
          continue
        }
        guard ["AXWindow","AXGroup","AXSplitGroup","AXScrollArea","AXTabGroup","AXUnknown"].contains(role),
          let children = read(next, "AXChildren") as? [AXUIElement] else { continue }
        queue.append(contentsOf: children.prefix(32))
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
       gallery ? last != document : !matches(last, url) { return nil }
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
                   verifiedDocument: true, frame: frame, region: found.crop)
      }
      if gallery { return nil }
    }
    return Tab(title: windowName(actualTitle), windowTitle: caption,
               verifiedDocument: document != nil, frame: frame)
  }

  private static func isGallery(_ url: URL) -> Bool {
    url.scheme == "https" && ["www.canva.com","canva.com"].contains(url.host) &&
      url.user == nil && url.password == nil && url.port == nil &&
      (["", "/", "/projects", "/vi_vn", "/vi_vn/"].contains(url.path) || url.path.hasPrefix("/folder/"))
  }

  private static func designRegion(_ window: AXUIElement, frame: CGRect, target: URL, gallery: Bool,
      read: (AXUIElement,String) -> CFTypeRef?) -> (crop: CGRect, name: String)? {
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
              gallery ? isGallery(location) : matches(location.absoluteString, target) else { continue }
      }
      if inside && (gallery ? role == "AXLink" : role == "AXGroup" || role == "AXButton") {
        if gallery {
          guard let raw = read(node,"AXURL"),
                let link = (raw as? URL) ?? (raw as? String).flatMap(LinkIdentity.address),
                matches(link.absoluteString, target) else { continue }
        }
        let label = (read(node,"AXDescription") as? String).flatMap { $0.isEmpty ? nil : $0 }
          ?? read(node,"AXTitle") as? String ?? ""
        let page = label.range(of: #"(?i)^(trang|page) [0-9]+$"#, options: .regularExpression) != nil
        if gallery || page {
          var point = CGPoint.zero, size = CGSize.zero
          if let p = read(node,"AXPosition"), let s = read(node,"AXSize"),
             CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID(),
             AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size) {
            let rect = CGRect(origin:point,size:size).offsetBy(dx:-frame.minX,dy:-frame.minY)
            if safe.contains(rect), size.width >= 68, size.height >= 35 {
              if gallery, size.width < frame.width * 0.55, !label.isEmpty {
                return (rect.insetBy(dx: 2, dy: 2), label)
              }
              if !gallery {
                let first = label.hasSuffix(" 1")
                if first && role == "AXGroup" && size.width > 200 { return (rect,label) }
                if first || fallback == nil { fallback = rect }
              }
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

  static func supportsLocalPreview(_ link: LinkIdentity) -> Bool {
    isDocument(link.url) || isShortDesign(link.url) || (link.host == "script.google.com" && link.url.path.contains("/projects/"))
      || (link.host == "gemini.google.com" && link.url.path.contains("/app/"))
  }

  enum Permission {
    case title, image
    var label: String {
      self == .title ? "Cần Trợ năng để đọc tên tab" : "Chuột phải → Chọn cửa sổ xem trước"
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
    let document = isDocument(link.url) || isShortDesign(link.url)
    if !named && !AXIsProcessTrusted() { return .title }
    if document && !screenAvailable { return .image }
    return nil
  }

  // Preflight and the immediate prompt result can precede the user's decision.
  // Never treat a past "true" as authorization. ScreenCaptureKit enforces current access.
  @MainActor private static var confirmedByKit = false
  @MainActor private static var deniedInSession = false
  @MainActor static var screenAvailable: Bool {
    confirmedByKit || CGPreflightScreenCaptureAccess()
  }

  @MainActor @discardableResult static func requestDocumentPreview() -> Bool {
    deniedInSession = false
    UserDefaults.standard.set(true, forKey: "documentPreviewRequested")
    return CGRequestScreenCaptureAccess()
  }

  static func mayCheckScreen(preflight: Bool, requested: Bool, rejected: Bool) -> Bool {
    preflight || (requested && !rejected)
  }

  @MainActor private static func canTryPreview() -> Bool {
    let prefs = UserDefaults.standard
    // In 1.18 this key was written only when the user explicitly requested
    // previews. The stored result can be false even after approving the dialog.
    let requested = prefs.bool(forKey: "documentPreviewRequested")
      || prefs.object(forKey: "documentPreviewGranted") != nil
    return mayCheckScreen(preflight: CGPreflightScreenCaptureAccess(), requested: requested, rejected: deniedInSession)
  }
  @MainActor private static var pending: Task<Void, Never>?

  @MainActor static func enrich(_ item: ClipItem) {
    pending?.cancel()
    pending = nil
    guard item.type == .link, let text = item.text, let link = LinkIdentity(text) else { return }
    let bundle = item.sourceBundleID ?? ""
    let local = supportsLocalPreview(link)
    let document = isDocument(link.url) || isShortDesign(link.url)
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
      let candidates = direct ? [bundle] : ["com.brave.Browser"]
      let apps = candidates.filter { !Settings.shared.isIgnoringSourceApp($0) }
        .flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
        .filter { !$0.isTerminated && !$0.isHidden }
      guard let app = apps.first(where: { $0.isActive }) ?? (apps.count == 1 ? apps.first : nil)
      else { return }
      let pid = app.processIdentifier
      var target = link.url
      if isShortDesign(link.url) {
        guard direct, app.isActive, let resolved = await ShortDesign.resolve(link.url), current() else { return }
        target = resolved
      }
      let verifiedTarget = target
      func readTab() async -> Tab? {
        await Task.detached(priority: .userInitiated) {
          Self.tab(pid, url: verifiedTarget, requireSelection: fallback)
        }.value
      }
      for delay in [0, 100, 280, 550] {
        if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
        guard current(), !app.isTerminated else { return }
        guard let tab = await readTab() else {
          if local { log.info("Tab verification pending") }
          continue
        }
        guard current() else { return }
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
        guard canTryPreview() else { log.info("Preview requires user selection"); return }
        let windows: [SCWindow]
        do {
          // Full-screen Brave may already be on another Space by the
          // time the clipboard poll fires. Still require a unique PID,
          // window frame, title and verified URL before and after capture.
          windows = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false).windows
          confirmedByKit = true
          deniedInSession = false
        } catch {
          let code = (error as NSError).code
          log.info("Window list unavailable, code \(code, privacy: .public)")
          confirmedByKit = false
          if code == -3801 { deniedInSession = true; return }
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
              let image = await snapshot(SCContentFilter(desktopIndependentWindow: window), size: window.frame.size, url: verifiedTarget, region: tab.region),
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

  static func isShortDesign(_ url: URL) -> Bool {
    url.scheme == "https" && url.host == "canva.link" && url.user == nil && url.password == nil &&
      url.port == nil && url.query == nil && url.fragment == nil &&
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
    if url.path.hasPrefix("/document/") || url.path.hasPrefix("/pages/") {
      let width = min(820, size.width * 0.77, (size.height-274)*1.72)
      return CGRect(x:(size.width-width)/2,y:252,width:width,height:width/1.72).integral
    }
    return CGRect(x:size.width*0.16, y:215, width:size.width*0.68, height:size.height-235).integral
  }

  private static func snapshot(_ filter: SCContentFilter, size: CGSize, url: URL, region: CGRect?) async -> CGImage? {
    guard let crop = region ?? documentRect(size, url: url),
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
      let refined = DocumentCanvas.refine(window, size:size, url:url, region:region, fallback:crop)
      return thumbnail(window, size:size, crop:refined)
    } catch {
      let code = (error as NSError).code
      log.info("Document capture unavailable, code \(code, privacy: .public)")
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

  // The system picker can grant a single window without permanent access.
  // Verify the same document before and after capture even with that grant.
  @MainActor static func pickedPreview(_ filter: SCContentFilter, item: ClipItem) async -> Bool {
    let store = ClipboardStore.shared
    func present() -> Bool {
      let match: (ClipItem) -> Bool = { $0.id == item.id && $0.type == .link && $0.text == item.text }
      return store.history.contains(where: match) || store.pinboards.contains { $0.items.contains(where: match) }
    }
    guard present(), let link = item.text.flatMap(LinkIdentity.init), isDocument(link.url) || isShortDesign(link.url),
          filter.includedWindows.count == 1, let window = filter.includedWindows.first,
          let source = window.owningApplication, browsers.contains(source.bundleIdentifier),
          !Settings.shared.isIgnoringSourceApp(source.bundleIdentifier) else { return false }
    let pid = source.processID
    let target: URL
    if isShortDesign(link.url) {
      guard let resolved = await ShortDesign.resolve(link.url) else { return false }
      target = resolved
    } else { target = link.url }
    func read() async -> Tab? {
      await Task.detached(priority: .userInitiated) { tab(pid, url: target, requireSelection: false) }.value
    }
    guard let tab = await read(), tab.verifiedDocument, isWindow(window, pid: pid, tab: tab),
          let name = subject(tab.title, for: link), present(),
          let image = await snapshot(filter, size: window.frame.size, url: target, region: tab.region),
          await read() == tab, present() else { return false }
    store.updatePickedTitle(name, item: item)
    ClipboardArtwork.store(image, for: link.previewKey)
    await store.saveDocumentArtwork(image, for:item, key:link.previewKey)
    log.info("Selected document thumbnail ready")
    return true
  }
}
