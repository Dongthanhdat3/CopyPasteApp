import AppKit

struct ClipItem: Identifiable, Codable, Equatable {
  let id: UUID
  // Keep a readable text/RTF record for older CP versions sharing this store.
  private var storedType: ClipType
  private var table: Bool?
  var type: ClipType {
    get { table == true ? .table : storedType }
    set { storedType = newValue == .table ? .richText : newValue; table = newValue == .table ? true : nil }
  }
  enum CodingKeys: String, CodingKey {
    case id, storedType = "type", table, text, rtfData, htmlData, imageFileName, imageHash, fileURLs, mediaID, mediaVersions
    case colorHex, sourceBundleID, sourceAppName, customTitle, copiedPageTitle, previewKeywords, messageSource, createdAt
  }
  var text: String?
  var rtfData: Data?
  var htmlData: Data?
  var imageFileName: String?
  var imageHash: String?
  var fileURLs: [String]
  var mediaID: UUID?
  var mediaVersions: [Int:String]?
  var colorHex: String?

  var sourceBundleID: String?
  var sourceAppName: String?

  var customTitle: String?
  var copiedPageTitle: String?
  var previewKeywords: String?
  var messageSource: String?
  var createdAt: Date

  init(
    id: UUID = UUID(),
    type: ClipType,
    text: String? = nil,
    rtfData: Data? = nil,
    htmlData: Data? = nil,
    imageFileName: String? = nil,
    imageHash: String? = nil,
    fileURLs: [String] = [],
    colorHex: String? = nil,
    sourceBundleID: String? = nil,
    sourceAppName: String? = nil,
    customTitle: String? = nil,
    createdAt: Date = Date()
  ) {
    self.id = id
    self.storedType = type == .table ? .richText : type
    self.table = type == .table ? true : nil
    self.text = text
    self.rtfData = rtfData
    self.htmlData = htmlData
    self.imageFileName = imageFileName
    self.imageHash = imageHash
    self.fileURLs = fileURLs
    self.colorHex = colorHex
    self.sourceBundleID = sourceBundleID
    self.sourceAppName = sourceAppName
    self.customTitle = customTitle
    self.createdAt = createdAt
  }

  var charCount: Int { text?.count ?? 0 }

  var plainText: String? {
    switch type {
    case .image:
      return nil
    case .color:
      return colorHex
    case .file:
      let paths = fileURLs.map { URL(string: $0)?.path ?? $0 }
      return paths.isEmpty ? nil : paths.joined(separator: "\n")
    case .text, .richText, .table, .link:
      return text
    }
  }

  var displayTitle: String {
    if let t = customTitle, !t.isEmpty { return t }
    switch type {
    case .link:
      if let t = text, let link = LinkIdentity(t) {
        return link.choosingTitle(custom: nil, copied: copiedPageTitle, fetched: nil)
      }
      return text ?? String(localized: "Link")
    case .image:
      return imageFileName != nil ? String(localized: "Image") : String(localized: "Image")
    case .file:
      return fileURLs.first.flatMap { URL(string: $0)?.lastPathComponent } ?? "File"
    case .color:
      return colorHex ?? String(localized: "Color")
    default:
      let firstLine = (text ?? "").split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
      return firstLine.isEmpty ? type.label : String(firstLine.prefix(60))
    }
  }

  var searchableText: String {
    let keywords =
      type == .link
      ? text?.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        .removingPercentEncoding : nil
    let link = type == .link ? LinkIdentity(text ?? "") : nil
    let youtube = link?.brand == "YouTube" || link?.brand == "YouTube Music"
    let subject = [link?.displaySubject, link?.brand, link?.accountLabel, link?.productName,
                   youtube ? "youtube youtobe youtu.be you tube" : nil, previewKeywords]
      .compactMap { $0 }.joined(separator: " ")
    return [
      customTitle, copiedPageTitle, subject, text, keywords, sourceAppName,
      fileURLs.joined(separator: " "), colorHex,
    ]
    .compactMap { $0 }
    .joined(separator: " ")
    .lowercased()
  }

  func sameContent(as other: ClipItem) -> Bool {
    guard type == other.type else { return false }
    switch type {
    case .image:
      if let h = imageHash, let oh = other.imageHash { return h == oh }
      return imageFileName == other.imageFileName
    case .color:
      return colorHex == other.colorHex
    case .file:
      guard fileURLs == other.fileURLs else { return false }
      // A new photo may reuse a name after the previous one was removed.
      if let a = mediaVersions, let b = other.mediaVersions { return a == b }
      return mediaVersions == nil && other.mediaVersions == nil
    default:
      return text == other.text
    }
  }
}
