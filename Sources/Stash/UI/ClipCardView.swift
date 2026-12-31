import AppKit
import SwiftUI

private struct PreviewInput: Equatable {
  let id: UUID
  let text: String?
  let type: ClipType
  let resource: String?
  let hash: String?
}

struct ClipCardView: View {
  let item: ClipItem
  let index: Int
  let selected: Bool

  @CPState private var hovering = false
  @CPState private var batchImages: [Int:NSImage] = [:]
  @CPState private var asset: ClipPreviewProvider.Preview?
  private var filePreview: ClipPreviewProvider.Preview? {
    asset ?? ClipPreviewProvider.cached(for: item)
  }
  private var preview: NSImage? { filePreview?.image }
  private var fileInfo: ClipPreviewProvider.FileInfo? { filePreview?.info }
  private var store: ClipboardStore { ClipboardStore.shared }
  private var settings: Settings { Settings.shared }
  private let link: LinkIdentity?
  private let paper: ClipPaper
  @CPState private var metrics: String?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  init(item: ClipItem, index: Int, selected: Bool) {
    self.item = item
    let identity = item.type == .link ? LinkIdentity(item.text ?? "") : CardSubject.location(item)
    self.paper = identity?.map == true ? .normal : ClipPaper.choose(item)
    self.index = index
    self.selected = selected
    self.link = identity
  }
  private var headerColor: Color {
    if item.sourceBundleID?.lowercased() == "com.apple.maps" || (link?.map == true && item.type != .link) {
      return Color(red: 0.11, green: 0.69, blue: 0.31)
    }
    return SourceColor.color(for: item.sourceBundleID)
  }

  var body: some View {
    VStack(spacing: 0) {
      header
      body_
    }
    .frame(width: settings.panelEdge.vertical ? nil : Theme.cardWidth)
    .clipShape(RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous))
    .background {
      if selected {
        RoundedRectangle(
          cornerRadius: Theme.cardCorner + Theme.selectedCardRing,
          style: .continuous
        )
        .fill(Theme.selection)
        .padding(-Theme.selectedCardRing)
      }
    }
    .overlay(
      RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous)
        .strokeBorder(
          selected ? Theme.selection : Theme.cardBorder,
          lineWidth: selected ? 1.5 : 1)
    )
    .shadow(color: .black.opacity(0.09), radius: 8, y: 3)
    .scaleEffect(!reduceMotion && hovering && !selected ? 1.008 : 1.0)
    .zIndex(selected ? 1 : 0)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.11), value: selected)
    .animation(.easeOut(duration: 0.14), value: hovering)
    .contentShape(Rectangle())
    .onHover { hovering = $0 }
    .onContinuousHover { phase in
      guard case .active = phase, store.pendingRows == nil, store.multiSelectedIDs.isEmpty,
        NSEvent.modifierFlags.intersection([.shift, .command, .control]).isEmpty,
        store.selectedID != item.id, store.barInputMode == .cards,
        let event = NSApp.currentEvent, [.mouseMoved, .scrollWheel].contains(event.type)
      else { return }
      store.previewCard(item.id)
    }
    .modifier(
      ClipCardInteractions(
        select: {
          AppController.shared.focusCards()
          if !store.multiSelectedIDs.contains(item.id) { store.select(item.id) }
        },
        extendSelection: {
          AppController.shared.focusCards()
          store.extendSelection(to: item.id)
        },
        toggleSelection: {
          AppController.shared.focusCards()
          store.toggleSelection(item.id)
          AppController.shared.nativePaste.selectionChanged()
        },
        paste: { AppController.shared.pasteSelection(containing: item) })
    )
    .modifier(CardReorder(item:item))
    .contextMenu { menu }
    .task(id: PreviewInput(id: item.id, text: item.text, type: item.type,
                           resource: item.imageFileName ?? item.mediaID?.uuidString ?? item.fileURLs.first,
                           hash: item.imageHash)) { await loadPreview() }
    .onDisappear { asset = nil; batchImages = [:] }
  }

  private var header: some View {
    ZStack {
      headerColor
      GeometryReader { bounds in
        let narrow = bounds.size.width < 180
        HStack(alignment: .center, spacing: narrow ? 2 : 8) {
          VStack(alignment: .leading, spacing: 2) {
            Text(cardTypeLabel)
              .minimumScaleFactor(0.82)
              .font(.system(size: 14, weight: .semibold))
              .foregroundStyle(Theme.headerText)
            Text(narrow ? item.createdAt.clipRelative : item.createdAt.clipRelativeLong)
              .minimumScaleFactor(0.84)
              .font(.system(size: 11))
              .foregroundStyle(Theme.headerSubText)
          }
          .lineLimit(1)
          Spacer(minLength: 4)
          appIconTile
            .scaleEffect(narrow ? 0.55 : 1)
            .frame(width: narrow ? 35 : 64)
        }
        .padding(.leading, narrow ? 9 : 14).padding(.trailing, narrow ? 0 : -5)
        .frame(height: Theme.headerHeight)
      }
    }
    .frame(height: Theme.headerHeight).clipped()
  }

  private var cardTypeLabel: String {
    if item.type == .file, item.fileURLs.count > 1 {
      return String(localized: "\(item.fileURLs.count) file")
    }
    if let title = item.customTitle, !title.isEmpty { return title }
    if paper == .terminal { return "Terminal" }
    if paper == .code { return "Mã nguồn" }
    if paper == .table { return "Bảng" }
    if let link {
      return link.map && (item.type != .link || item.sourceBundleID?.lowercased() == "com.apple.maps") ? "Bản đồ" : "Link"
    }
    if fileInfo?.folder == true { return "Thư mục" }
    if item.type == .file,
      let ext = item.fileURLs.first.flatMap(URL.init(string:))?.pathExtension.lowercased()
    {
      if ["mp3", "m4a", "wav", "flac", "aac", "aiff", "ogg"].contains(ext) { return "Âm thanh" }
      if let category = item.category, category == .image || category == .video { return category.label }
      if !ext.isEmpty && ext.count <= 7 && ext.allSatisfy({ $0.isLetter || $0.isNumber }) {
        return ext.uppercased()
      }
    }
    return item.type.label
  }

  private var appIconTile: some View {
    let icon = AppIconProvider.icon(forBundleID: item.sourceBundleID)
    return Group {
      if icon === AppIconProvider.generic {
        let symbol =
          switch paper {
          case .code:
            item.sourceBundleID == "com.apple.dt.Xcode"
              ? "hammer.fill" : "chevron.left.forwardslash.chevron.right"
          case .terminal: "terminal.fill"
          case .table: "tablecells"
          case .note: "note.text"
          case .normal:
            link?.map == true ? "map.fill" : item.type == .link ? "link" : "doc.on.clipboard"
          }
        Image(systemName: symbol).font(.system(size: 22, weight: .semibold))
          .foregroundStyle(.white).frame(width: 44, height: 44)
          .background(.black.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
          .frame(width: 64, height: 64)
      } else {
        Image(nsImage: icon).resizable().interpolation(.high).frame(width: 64, height: 64)
      }
    }.help(sourceLabel)
  }

  private var sourceLabel: String {
    switch item.sourceBundleID {
    case "vn.wmos.launcher": return "Sixtwo Launch"
    case "vn.cp.clipboard": return "Sixtwo Stash"
    default: return item.sourceAppName ?? "Bảng nhớ tạm"
    }
  }

  private var body_: some View {
    let bleed = showsImage || (item.type == .file && (preview != nil || filePreview?.snippet != nil)) || link != nil || item.type == .link || item.type == .color
    let overlay = showsImage || item.type == .color
    return VStack(alignment: .leading, spacing: 0) {
      content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, bleed ? 0 : 11)
        .padding(.top, bleed ? 0 : 10)
        .overlay(alignment: .bottom) {
          if overlay {
            HStack(spacing: 5) {
              Text(metaLeft).lineLimit(1).truncationMode(.middle)
              if index < 9 {
                Text(settings.quickPasteModifierDisplay + String(index + 1)).fontWeight(.medium)
              }
            }.font(.system(size: 11)).foregroundStyle(.white)
              .padding(.horizontal, 8).padding(.vertical, 3)
              .background(.black.opacity(0.52), in: Capsule())
              .padding(.horizontal, 8).padding(.bottom, 8)
          }
        }
      if !overlay { footer.padding(.horizontal, 12).padding(.bottom, 8) }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(paper.paper)
  }
  private var showsImage: Bool {
    ClipPreviewProvider.showsImage(item) && (filePreview == nil || preview != nil)
  }
  @ViewBuilder private var content: some View {
    switch item.type {
    case .color:
      (Color(hex: item.colorHex ?? "") ?? Color.gray)
    case .image: imageCanvas
    case .file:
      if showsImage {
        imageCanvas
      } else {
        GeometryReader { proxy in
          if proxy.size.height < 60 {
            let name = item.fileURLs.first.flatMap(URL.init(string:))?.lastPathComponent
            Text(item.customTitle ?? name ?? item.displayTitle)
              .font(.system(size: 12, weight: .medium))
              .foregroundStyle(Theme.cardTextPrimary)
              .lineLimit(2).truncationMode(.middle)
              .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
          } else {
            fileContent
          }
        }.clipped()
      }
    case .link, .text, .richText, .table:
      if let link {
        WebTile(
          link: link, clipID: item.id, artworkID: item.mediaID, localTitle: item.type == .link ? item.copiedPageTitle : item.text,
          customTitle: item.customTitle
        ).id(
          link.url)
      } else if item.type != .link {
        SnippetTile(item: item, paper: paper)
      } else {
        Text(item.displayTitle).lineLimit(3).foregroundStyle(Theme.cardTextPrimary).padding(13)
      }
    }
  }
  private var imageCanvas: some View {
    GeometryReader { size in
      if let image = preview {
        let w = size.size.width
        let h = size.size.height
        Image(nsImage: image).resizable().interpolation(.high)
          .scaledToFill().frame(width: w, height: h).clipped()
      } else {
        placeholder("photo")
      }
    }
  }
  private var fileContent: some View {
    VStack(spacing: 6) {
      if item.fileURLs.count > 1 || fileInfo?.folder == true {
        let names =
          item.fileURLs.count > 1
          ? item.fileURLs.prefix(4).compactMap { URL(string: $0)?.lastPathComponent }
          : (fileInfo?.entries ?? [])
        if names.isEmpty {
          if let icon = fileInfo?.icon { Image(nsImage: icon).resizable().scaledToFit() }
        } else {
          VStack(spacing: 0) {
            ForEach(Array(names.prefix(3).enumerated()), id: \.offset) { index, name in
              HStack(spacing: 7) {
                if let image = batchImages[index] {
                  Image(nsImage: image).resizable().scaledToFit()
                    .frame(width: 34, height: 26).clipShape(RoundedRectangle(cornerRadius: 3))
                } else {
                  Image(systemName: Self.fileSymbol(name)).font(.system(size: 14))
                    .foregroundStyle(Self.fileTint(name)).frame(width: 18)
                }
                Text(name).font(.system(size: 12, weight: .medium)).foregroundStyle(
                  Theme.cardTextPrimary
                )
                .lineLimit(1).truncationMode(.middle).frame(
                  maxWidth: .infinity, alignment: .leading)
              }.frame(maxHeight: 30)
            }
          }.padding(.horizontal, 8).padding(.vertical, 5).frame(
            maxWidth: .infinity, maxHeight: .infinity
          )
          .background(Color.blue.opacity(0.065), in: RoundedRectangle(cornerRadius: 9))
        }
      } else if let snippet = filePreview?.snippet {
        let excerpt = ClipItem(id: item.id, type: .text, text: snippet)
        let style: ClipPaper = filePreview?.sourceCode == true ? .code : ClipPaper.choose(excerpt)
        SnippetTile(item: excerpt, paper: style).padding(10).background(style.paper)
      } else if let preview, fileInfo?.isMissing != true {
        let name = item.fileURLs.first.flatMap(URL.init(string:))?.lastPathComponent ?? ""
        GeometryReader { proxy in
          let w = proxy.size.width
          let h = proxy.size.height
          let document = ["pdf", "doc", "docx", "pages", "rtf", "txt", "pptx", "xlsx"].contains(
            (name as NSString).pathExtension.lowercased())
          ZStack {
            Self.fileTint(name).opacity(0.065)
            Image(nsImage: preview).resizable().interpolation(.high)
              .aspectRatio(contentMode: (document && preview.size.width > preview.size.height) || ["key","ppt","odp"].contains((name as NSString).pathExtension.lowercased()) ? .fit : .fill)
              .frame(width: w, height: h, alignment: document ? .top : .center)
          }.frame(width: w, height: h).clipped()
            .overlay(alignment: .bottomTrailing) {
              if let duration = filePreview?.duration, h > 36 {
                Label(duration, systemImage: "play.fill")
                  .font(.system(size: 11, weight: .medium)).monospacedDigit()
                  .foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 3)
                  .background(.black.opacity(0.68), in: Capsule()).padding(6)
              }
            }
        }
      } else if let icon = fileInfo?.icon {
        Image(nsImage: icon).resizable().scaledToFit().frame(maxWidth: 78, maxHeight: 78)
          .opacity(fileInfo?.isMissing == true ? 0.45 : 1)
      } else {
        placeholder("doc")
      }
      if item.fileURLs.count == 1 {
        Text(
          item.customTitle ?? item.fileURLs.first.flatMap(URL.init(string:))?.lastPathComponent
            ?? item.displayTitle
        )
        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.cardTextPrimary)
        .lineLimit(2).truncationMode(.middle).layoutPriority(1).multilineTextAlignment(.center)
        .padding(.horizontal, preview != nil || filePreview?.snippet != nil ? 12 : 0)
      }
      if fileInfo?.isMissing == true {
        Text("Không tìm thấy file").font(.system(size: 11)).foregroundStyle(Theme.cardTextSecondary)
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
  }
  private static func fileTint(_ name: String) -> Color {
    switch (name as NSString).pathExtension.lowercased() {
    case "pdf": return .red
    case "xls", "xlsx", "csv", "numbers": return .green
    case "key", "ppt", "pptx", "zip", "rar", "7z": return .orange
    case "wav", "mp3", "m4a", "mp4", "mov": return .purple
    default: return .blue
    }
  }
  private static func fileSymbol(_ name: String) -> String {
    switch (name as NSString).pathExtension.lowercased() {
    case "jpg", "heic", "gif", "jpeg", "png", "tiff", "webp", "svg": return "photo"
    case "mp3", "wav", "flac", "m4a": return "music.note"
    case "mov", "mp4", "mkv": return "film"
    case "zip", "rar", "7z": return "doc.zipper"
    case "swift", "py", "js", "ts", "html", "css": return "chevron.left.forwardslash.chevron.right"
    case "xlsx", "csv", "numbers": return "tablecells"
    case "": return "folder.fill"
    default: return "doc.text"
    }
  }
  private func loadPreview() async {
    let scale = NSScreen.main?.backingScaleFactor ?? 2
    if item.type == .table {
      let text = item.text ?? ""
      let label = await Task.detached(priority: .utility) {
        let size = TableClip.dimensions(text)
        return "\(size.rows) hàng × \(size.columns) cột"
      }.value
      if !Task.isCancelled { metrics = label }
      return
    }
    if [.text, .richText].contains(item.type) {
      let text = item.text ?? ""
      let count = await Task.detached(priority: .utility) { text.count }.value
      if !Task.isCancelled { metrics = String(localized: "\(count) ký tự") }
      return
    }
    guard item.type == .image || item.type == .file else { return }
    if item.type == .file && item.fileURLs.count > 1 {
      batchImages = [:]
      for (index, raw) in FinderMedia.resolved(item, preview: true).prefix(3).enumerated() {
        guard !Task.isCancelled else { return }
        let single = ClipItem(type: .file, fileURLs: [raw])
        if let image = await ClipPreviewProvider.document(single, scale: scale), !Task.isCancelled {
          batchImages[index] = image
        }
      }
      return
    }
    let result = await ClipPreviewProvider.load(item, scale: scale)
    guard !Task.isCancelled, result !== asset else { return }
    asset = result
  }

  private func placeholder(_ symbol: String) -> some View {
    Image(systemName: symbol).font(.system(size: 30))
      .foregroundStyle(Theme.cardTextTertiary)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private var footer: some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack(alignment: .bottom, spacing: 6) {
        // A path is worth reading in full, so it wraps rather than
        // collapsing to an ellipsis; everything else stays one line.
        Text(metaLeft)
          .font(.system(size: 11))
          .foregroundStyle(paper.dark ? Color.white.opacity(0.72) : Color.black.opacity(0.57))
          .lineLimit(1)
          .truncationMode(.middle)
          .multilineTextAlignment(.leading)
          .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 4)
        if index < 9 {
          HStack(spacing: 3) {
            Text(settings.quickPasteModifierDisplay)
              .font(.system(size: 11, weight: .semibold))
            Text("\(index + 1)")
              .font(.system(size: 11, weight: .semibold))
          }
          .foregroundStyle(paper.dark ? Color.white.opacity(0.65) : Color.black.opacity(0.47))
        }
      }
    }
    .padding(.top, link != nil ? 3 : 6)
  }

  private var isSingleImageFile: Bool {
    ClipPreviewProvider.imageFileURL(for: item) != nil
  }

  /// NSHomeDirectory is the sandbox container in the App Store build, so the
  /// real home comes from the account record instead.
  private static let homePath: String = {
    if let home = getpwuid(getuid())?.pointee.pw_dir { return String(cString: home) }
    return NSHomeDirectory()
  }()

  private static func abbreviatedPath(_ path: String) -> String {
    if path == homePath { return "~" }
    guard path.hasPrefix(homePath + "/") else { return path }
    return "~" + path.dropFirst(homePath.count)
  }

  private var metaLeft: String {
    if let link, link.map && item.type != .link {
      return link.coordinate != nil ? "Tọa độ" : "Địa chỉ"
    }
    switch item.type {
    case .text, .richText, .table:
      return metrics ?? ""
    case .link:
      return link?.caption ?? item.text ?? ""
    case .file:
      guard item.fileURLs.count == 1,
        let url = item.fileURLs.first.flatMap(URL.init(string:))
      else {
        return "Đã chọn \(item.fileURLs.count) mục"
      }
      if isSingleImageFile { return filePreview?.dimensions ?? url.lastPathComponent }
      if fileInfo?.isMissing == true { return Self.abbreviatedPath(url.path) }
      let parent = Self.abbreviatedPath(url.deletingLastPathComponent().path)
      if let size = fileInfo?.size { return parent + " · " + size }
      return parent
    case .image: return filePreview?.dimensions ?? "Ảnh"
    case .color:
      return item.colorHex ?? String(localized: "Màu sắc")
    }
  }

  @ViewBuilder
  private var menu: some View {
    // Paste and Copy act on the whole multi-selection when this card is
    // part of it, the same way Delete does.
    let selection = AppController.shared.selection(containing: item)

    Button {
      AppController.shared.pasteSelection(containing: item)
    } label: {
      Label(
        AppController.shared.pasteMenuTitle(clipCount: selection.count),
        systemImage: "doc.on.clipboard")
    }

    Button {
      AppController.shared.pasteSelection(containing: item, format: .plainText)
    } label: {
      Label("Dán dưới dạng văn bản thuần", systemImage: "text.alignleft")
    }
    .disabled(!selection.contains { $0.plainText != nil })

    Button {
      AppController.shared.pasteSelection(containing: item, format: .cleanFormatting)
    } label: {
      Label("Dán với định dạng đã làm sạch", systemImage: "paintbrush")
    }
    .disabled(!selection.contains(where: FormatConverter.canConvert))

    Button {
      AppController.shared.pasteSelection(containing: item, format: .markdown)
    } label: {
      Label("Dán dưới dạng Markdown", systemImage: "number")
    }
    .disabled(!selection.contains(where: FormatConverter.canConvert))

    Button {
      AppController.shared.copySelection(containing: item)
    } label: {
      Label(
        selection.count > 1 ? "Sao chép \(selection.count) mục" : "Sao chép",
        systemImage: "doc.on.doc")
    }

    Divider()

    Button {
      AppController.shared.editItem(item)
    } label: {
      Label("Chỉnh sửa", systemImage: "pencil")
    }
    .disabled(!isEditable)

    Button {
      renameItem()
    } label: {
      Label("Đổi tên…", systemImage: "pencil.line")
    }

    Divider()

    Menu {
      if store.pinboards.isEmpty {
        Button("Chưa có bảng ghim") {}
          .disabled(true)
      } else {
        ForEach(store.pinboards) { b in
          Button {
            store.saveToPinboard(item, boardID: b.id)
          } label: {
            Label {
              Text(b.name)
            } icon: {
              Image(nsImage: Self.pinboardMenuIcon(color: NSColor(b.color)))
                .renderingMode(.original)
            }
          }
        }
      }
      Divider()
      Button {
        pinToNewBoard()
      } label: {
        Label("Tạo bảng ghim…", systemImage: "plus")
      }
    } label: {
      Label("Ghim", systemImage: "pin")
    }

    Divider()

    if item.type == .link, let link, selection.count == 1 {
      if BrowserSubject.missingPermission(link, named: item.copiedPageTitle != nil) == .title {
        Button {
          AppController.shared.hideBar()
          BrowserSubject.Permission.title.request()
        } label: { Label("Cho phép đọc tên tab…", systemImage: "lock.open") }
      }
    }

    Button {
      AppController.shared.showPreview(for: item)
    } label: {
      Label("Xem trước", systemImage: "eye")
    }

    Button {
      AppController.shared.showSharePicker(for: item)
    } label: {
      Label("Chia sẻ", systemImage: "square.and.arrow.up")
    }

    Divider()

    Button(role: .destructive) {
      AppController.shared.deleteSelection(containing: item)
    } label: {
      Label(deleteMenuTitle, systemImage: "trash")
    }
  }

  private var deleteMenuTitle: String {
    let count = store.multiSelectedIDs.contains(item.id) ? store.multiSelectedIDs.count : 1
    return count > 1 ? String(localized: "Xóa \(count) mục") : String(localized: "Xóa")
  }

  private var isEditable: Bool {
    [.text, .richText, .table, .link, .color].contains(item.type)
  }

  private func renameItem() {
    if let title = TextPrompt.run(
      title: String(localized: "Đổi tên"), message: String(localized: "Tiêu đề thẻ"),
      defaultValue: item.customTitle ?? "")
    {
      store.setTitle(title, for: item)
    }
  }

  private func pinToNewBoard() {
    if let name = TextPrompt.run(
      title: String(localized: "Tạo bảng ghim"), message: String(localized: "Tên"))
    {
      let board = store.addPinboard(name: name)
      store.saveToPinboard(item, boardID: board.id)
    }
  }

  private static func pinboardMenuIcon(color: NSColor) -> NSImage {
    let size = NSSize(width: 12, height: 12)
    let image = NSImage(size: size, flipped: false) { rect in
      color.setFill()
      NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
      return true
    }
    image.isTemplate = false
    return image
  }
}
