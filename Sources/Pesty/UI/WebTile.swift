import SwiftUI

struct WebTile: View {
  let link: LinkIdentity
  let clipID: UUID
  var artworkID: UUID? = nil
  var localTitle: String?
  var customTitle: String?
  @CPState private var artworkRevision = 0
  @CPState private var visible = false
  @Environment(\.accessibilityReduceMotion) private var reduced
  private var fetch: Bool { visible && PreviewGate.shared.open && link.permitsLoading }

  var body: some View {
    let _ = artworkRevision
    // A recycled cell reads the same image synchronously, before onAppear or task.
    let page = PagePreviews.peek(link)
    let localPhoto = ClipboardArtwork.cached(link.previewKey)
    let photo = BrowserSubject.isDocument(link.url) ? (localPhoto ?? page?.photo) : (page?.photo ?? localPhoto)
    let raw = link.choosingTitle(custom: customTitle, copied: localTitle, fetched: page?.title)
    let subject = raw == link.displaySubject ? link.cardSubject : raw
    let job = link.kind == .work ? LinkIdentity.splitJob(subject) : nil
    let title = job?.role ?? subject
    let account = link.accountLabel.flatMap { $0.contains(" · ") && title != $0 ? nil : $0 }
    let credit = page?.credit ?? job?.company ?? account
    let subtitle: String = {
      if title == link.cardSubject, link.documentExtension != nil { return link.url.lastPathComponent }
      if title == link.cardSubject, let product = link.productName { return product }
      if title == link.cardSubject && title.hasPrefix("Nhóm · ") && link.groupCoverURL != nil {
        return "Nhóm Facebook"
      }
      if photo == nil && link.kind == .chat && title == "Cuộc trò chuyện" {
        switch link.host {
        case "chat.google.com": return "Google Chat"
        case "web.telegram.org": return "Telegram"
        case "messenger.com": return "Messenger"
        default: return link.brand
        }
      }
      return title
    }()
    GeometryReader { geom in
      let w = geom.size.width
      let h = geom.size.height
      let caption = min(h, link.clipVideoID != nil || subtitle.count > 25 ? CGFloat(39) : CGFloat(24))
      VStack(alignment: .leading, spacing: 0) {
        if h > 64 {
          ZStack {
            if let photo {
              Image(nsImage: photo).resizable().interpolation(.high)
                .aspectRatio(contentMode: BrowserSubject.isDocument(link.url) || link.host == "canva.link" || (link.documentExtension != nil && photo.size.width > photo.size.height) ? .fit : .fill)
                .frame(width: w, height: h - caption, alignment: link.documentExtension != nil || link.scribdDocument != nil ? .top : .center).clipped()
                .background(Color(white: 0.95))
                .transition(.opacity)
              if page?.pin == true {
                Image(systemName: "mappin.circle.fill").font(.system(size: 23))
                  .symbolRenderingMode(.palette).foregroundStyle(.white, .red)
                  .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
              } else if let label = credit, label != title {
                VStack {
                  Spacer()
                  Text(label).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    .foregroundStyle(.white).padding(.horizontal, 9).padding(.vertical, 4)
                    .background(.black.opacity(0.66), in: Capsule())
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                }
              }
            } else {
              LinkCover(link: link, subject: subtitle, icon: page?.icon, employer: job?.company ?? page?.credit)
              if let permission = BrowserSubject.missingPermission(link, named: localTitle != nil) {
                Text(permission.label).font(.system(size: 11, weight: .medium))
                  .foregroundStyle(Color.black.opacity(0.66)).lineLimit(1).minimumScaleFactor(0.8)
                  .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 3)
                  .help(permission == .image ? "Chọn đúng cửa sổ đang mở tài liệu từ menu chuột phải." : "Bạn có thể thay đổi quyền trong Cài đặt hệ thống.")
              }
            }
          }.frame(width: w, height: h - caption).clipped()
            .animation(reduced ? nil : .easeOut(duration: 0.12), value: photo != nil)
        }
        Text(subtitle).font(.system(size: 14, weight: .semibold))
          .foregroundStyle(Theme.cardTextPrimary).lineLimit(2).minimumScaleFactor(0.90)
          .multilineTextAlignment(.leading)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
          .padding(.horizontal, 12)
      }.frame(width: w, height: h, alignment: .topLeading).clipped()
    }
    .accessibilityElement(children: .combine)
    .accessibilityLabel([title, credit, link.host].compactMap { $0 }.joined(separator: ", "))
    .onReceive(NotificationCenter.default.publisher(for: ClipboardArtwork.changed)) { note in
      if note.object == nil || (note.object as? URL) == link.previewKey { artworkRevision &+= 1 }
    }
    .onReceive(NotificationCenter.default.publisher(for: PagePreviews.changed)) { note in
      if note.object == nil || (note.object as? URL) == link.previewKey { artworkRevision &+= 1 }
    }
    .onChange(of: page?.created, initial: true) {
      if let page { ClipboardStore.shared.indexPreview(page, for: link.url, id: clipID) }
    }
    .onScrollVisibilityChange(threshold: 0.01) { visible = $0 }
    .task(id: visible ? artworkID : nil) {
      guard visible, let artworkID, ClipboardArtwork.cached(link.previewKey) == nil else { return }
      let key = link.previewKey
      let saved = await Task.detached(priority:.utility) {
        DocumentArtwork.read(artworkID, for:key)
      }.value
      guard !Task.isCancelled, let saved, ClipboardArtwork.cached(key) == nil,
            ClipboardStore.shared.item(withID:clipID)?.mediaID == artworkID else { return }
      ClipboardArtwork.store(saved, for:key)
    }
    .task(id: fetch ? link.url.absoluteString : "") {
      guard fetch else { return }
      _ = await PagePreviews.load(link)
    }
  }
}

private struct LinkCover: View {
  let link: LinkIdentity
  let subject: String
  let icon: NSImage?
  let employer: String?

  var body: some View {
    let name = link.bundledArtwork
    let local = name.flatMap { SiteArtwork.image($0) }
    // Shared photos are handled above. A job logo belongs to its employer.
    let logo = local ?? icon
    GeometryReader { frame in
      let size = frame.size
      let side = min(size.width * 0.52, size.height * 0.61)
      Group {
        if link.map {
          VStack(spacing: 8) {
            Image(systemName: "mappin.circle.fill").font(.system(size: 24)).foregroundStyle(.red)
            if let point = link.coordinate {
              Text(String(format: "%.6f, %.6f", point.latitude, point.longitude)).monospacedDigit()
            } else {
              Text(link.place ?? subject)
            }
          }.font(.system(size: 16, weight: .semibold)).minimumScaleFactor(0.8)
        } else if let logo {
          if name == "gemini-og.png", local != nil {
            // Google's own social card has wide white margins around its wordmark.
            Image(nsImage: logo).resizable().interpolation(.high).scaledToFit()
              .frame(width: min(size.width * 1.8, size.height * 4.8), height: size.height * 2.8)
          } else {
            let wide = logo.size.width > logo.size.height * 1.25 || link.kind == .work
            Image(nsImage: logo).resizable().interpolation(.high).scaledToFit()
              .frame(width: wide ? size.width * 0.82 : side, height: side)
          }
        } else {
          Text(link.documentExtension?.uppercased() ?? employer ?? link.brand).font(.system(size: 22, weight: .semibold))
            .lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.7)
            .truncationMode(.middle).padding(.horizontal, 14)
        }
      }.frame(width: size.width, height: size.height).clipped()
    }
    .foregroundStyle(Theme.cardTextPrimary)
    .background(.white)
    .accessibilityHidden(true)
  }
}
