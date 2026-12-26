import AppKit
import SwiftUI

enum ClipPaper: Equatable {
  case normal, note, terminal, code, table
  static func choose(_ item: ClipItem) -> Self {
    if item.type == .table { return .table }
    guard item.type == .text || item.type == .richText else { return .normal }
    let id = item.sourceBundleID?.lowercased() ?? ""
    let snippet = String((item.text ?? "").prefix(440))
    if [
      "com.apple.terminal", "com.googlecode.iterm2", "dev.warp.warp-stable",
      "com.mitchellh.ghostty",
      "net.kovidgoyal.kitty", "org.alacritty", "co.zeit.hyper", "com.github.wez.wezterm",
      "com.raphaelamorim.rio",
    ].contains(id) {
      return .terminal
    }
    if id.hasPrefix("com.jetbrains.")
      || [
        "com.apple.dt.xcode", "com.microsoft.vscode", "com.microsoft.vscodeinsiders",
        "com.todesktop.230313mzl4w4u92", "dev.zed.zed", "com.sublimetext.4", "com.sublimetext.3",
        "com.panic.nova",
        "com.google.android.studio", "com.apple.swiftplaygrounds", "com.vscodium", "org.vim.macvim",
        "com.exafunction.windsurf", "com.github.atom",
      ].contains(id)
    {
      return .code
    }
    let lines = snippet.split(whereSeparator: \.isNewline)
    if snippet.contains("\t"),
      ["com.microsoft.excel", "com.apple.iwork.numbers"].contains(id)
        || (lines.count >= 2
          && lines.prefix(2).allSatisfy { $0.contains("\t") && !$0.hasPrefix("\t") })
    {
      return .table
    }
    let trimmed = snippet.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.hasPrefix("#!/") || trimmed.hasPrefix("$ ") || trimmed.hasPrefix("% ") {
      return .terminal
    }
    if trimmed.hasPrefix("```") || trimmed.hasPrefix("{\"")
      || (lines.count > 1
        && [
          "func ", "struct ", "import Swift", "import Foundation", "def ", "const ", "let ",
          "class ", "async function ", "SELECT ", "#include ", "public class ", "from ",
          "function ", "enum ", "import React", "<html", "<!DOCTYPE",
        ].contains(where: trimmed.hasPrefix)
        && (snippet.contains("{") || snippet.contains("(") || snippet.contains(" = ")
          || snippet.contains(" FROM ")))
    {
      return .code
    }
    if [
      "com.apple.mobilenotes", "com.apple.notes", "com.apple.stickies", "com.apple.iwork.pages",
      "net.shinyfrog.bear", "com.evernote.evernote",
    ].contains(id) {
      return .note
    }
    return .normal
  }
  var dark: Bool { self == .terminal || self == .code }
  var paper: Color {
    switch self {
    case .code: return Color(red: 0.14, green: 0.15, blue: 0.19)
    case .terminal: return Color(red: 0.067, green: 0.083, blue: 0.095)
    case .note: return Color(red: 1, green: 0.958, blue: 0.765)
    default: return Theme.cardBody
    }
  }
}

// Compute only the excerpt visible in a card. No clipboard data is executed or
// reformatted for paste. Match whole tokens so a comment never recolours a string.
@MainActor private enum SnippetText {
  static let patterns = [
    #"//[^\n]*|/\*[\s\S]*?\*/|#[^\n]*"#,
    #""(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|`[^`\n]*`"#,
    #"\b(?:actor|async|await|let|func|enum|var|import|public|private|struct|class|for|in|of|if|else|case|switch|guard|return|throws|throw|try|catch|do|while|true|false|nil|self|extension|protocol|final|static|const|new|function|default|export|type|interface|def|from|as|and|or|except|None|True|False|with|int|void|val|SELECT|FROM|AS|JOIN|WHERE|ORDER|BY|GROUP|INSERT|UPDATE|DELETE|LIMIT)\b"#,
    #"\b(?:0x[\da-fA-F]+|\d+(?:\.\d+)?)\b"#,
    #"@[A-Za-z_]+|\b[A-Z][A-Za-z_\d]*\b"#,
    #"\.[\w]+|\b\w+(?=\()"#,
  ]
  static let code = try! NSRegularExpression(
    pattern: patterns.map { "(" + $0 + ")" }.joined(separator: "|"))
  static let shell = try! NSRegularExpression(
    pattern:
      #"(#[^\n]*)|("[^"\n]*"|'[^'\n]*')|((?:^|[|;&$%>]\s*)[\w./~+-]+)|((?<!\w)--?[\w-]+)|(\$\w+|[|&;<>]+)|(\b(?:error|warning|failed|fatal)\b)"#,
    options: [.anchorsMatchLines, .caseInsensitive])
  static let escape = try! NSRegularExpression(pattern: "\u{1b}\\[[0-?]*[ -/]*[@-~]")
  static let codePalette = ["#98A7B2", "#FF997E", "#FF84B5", "#FFD080", "#86DBE9", "#C3ABFF"]
  static let shellPalette = ["#91A4A8", "#FFD68B", "#73EBB4", "#91C5FF", "#CCAEFF", "#FF8C87"]
  static let cache: NSCache<NSString, NSAttributedString> = {
    let c = NSCache<NSString, NSAttributedString>()
    c.countLimit = 100
    c.totalCostLimit = 2 * 1024 * 1024
    return c
  }()
  static func excerpt(_ item: ClipItem, _ style: ClipPaper) -> AttributedString {
    let raw = String((item.text ?? "").prefix(900))
    let key = "\(item.id)-\(style)-\(raw.hashValue)-\(item.rtfData?.count ?? 0)" as NSString
    if let value = cache.object(forKey: key) { return AttributedString(value) }
    let range = NSRange(location: 0, length: raw.utf16.count)
    let text =
      style.dark
      ? escape.stringByReplacingMatches(in: raw, range: range, withTemplate: "")
        .replacingOccurrences(of: "\t", with: "  ") : raw
    let a = NSMutableAttributedString(string: text)
    let all = NSRange(location: 0, length: a.length)
    if style.dark {
      let terminal = style == .terminal
      let palette = terminal ? shellPalette : codePalette
      let regex = terminal ? shell : code
      for match in regex.matches(in: text, range: all) {
        if let i = (1..<match.numberOfRanges).first(where: {
          match.range(at: $0).location != NSNotFound
        }),
          let color = NSColor(hex: palette[i - 1])
        {
          a.addAttribute(.foregroundColor, value: color, range: match.range(at: i))
        }
      }
    } else if let rtf = item.rtfData, rtf.count <= 48 * 1024,
      let formatted = NSAttributedString(rtf: rtf, documentAttributes: nil),
      formatted.string.hasPrefix(text)
    {
      formatted.enumerateAttributes(in: all, options: []) { attributes, r, _ in
        if let font = attributes[.font] as? NSFont {
          let traits = font.fontDescriptor.symbolicTraits.intersection([.bold, .italic])
          let base = NSFont.systemFont(ofSize: 13).fontDescriptor
          if let copy = NSFont(descriptor: base.withSymbolicTraits(traits), size: 13) {
            a.addAttribute(.font, value: copy, range: r)
          }
        }
        if let line = attributes[.underlineStyle] as? Int {
          a.addAttribute(.underlineStyle, value: line, range: r)
        }
        if let color = (attributes[.foregroundColor] as? NSColor)?.usingColorSpace(.sRGB),
          color.saturationComponent > 0.23
        {
          a.addAttribute(
            .foregroundColor,
            value: NSColor(
              srgbRed: color.redComponent * 0.70, green: color.greenComponent * 0.70,
              blue: color.blueComponent * 0.70, alpha: 1), range: r)
        }
      }
    }
    if style == .note, let first = text.firstIndex(where: \.isNewline), text[..<first].count <= 54 {
      a.addAttribute(
        .font, value: NSFont.boldSystemFont(ofSize: 14),
        range: NSRange(text.startIndex..<first, in: text))
    }
    cache.setObject(a, forKey: key, cost: a.length * 16)
    return AttributedString(a)
  }
}
struct SnippetTile: View {
  let item: ClipItem
  let paper: ClipPaper
  var body: some View {
    GeometryReader { proxy in
      if paper == .table {
        let capacity = max(3, min(8, Int(proxy.size.width / 49)))
        let sample = TableClip.rows(String((item.text ?? "").prefix(8192)),limit: 36,columns: 64)
        let start = sample.count * 23 <= Int(proxy.size.height) ? 0 : sample.firstIndex(where: { $0.contains(where: { !$0.isEmpty }) }) ?? 0
        let visible = sample.dropFirst(start).prefix(max(1,Int(proxy.size.height / 23)+1))
        let col = visible.allSatisfy({ $0.count <= capacity }) ? 0 : visible.compactMap { $0.firstIndex(where: { !$0.isEmpty }) }.min() ?? 0
        let rows = visible.map { Array($0.dropFirst(col).prefix(capacity)) }
        let n = max(1, rows.map(\.count).max() ?? 1)
        VStack(spacing: 1) {
          ForEach(Array(rows.indices), id: \.self) { i in
            HStack(spacing: 1) {
              ForEach(0..<n, id: \.self) { j in
                Text(rows[i].indices.contains(j) ? rows[i][j] : "")
                  .font(.system(size: 11, weight: i == 0 ? .semibold : .regular)).lineLimit(1)
                  .minimumScaleFactor(0.8)
                  .padding(.horizontal, 3).frame(
                    minWidth: 0, maxWidth: .infinity, minHeight: 22, alignment: .leading
                  )
                  .foregroundStyle(Color.black.opacity(0.84))
                  .background(i == 0 ? Color(red: 0.8, green: 0.93, blue: 0.85) : .white)
              }
            }
          }
        }.background(Color.gray.opacity(0.22)).frame(
          width: proxy.size.width, alignment: .topLeading)
      } else if paper == .normal, let message = MessageExcerpt.read(item) {
        MessageThumbnail(message: message).frame(width: proxy.size.width, alignment: .topLeading)
      } else {
        Text(SnippetText.excerpt(item, paper))
          .font(
            paper.dark
              ? .system(size: 11.5, weight: .regular, design: .monospaced) : .system(size: 13)
          )
          .foregroundStyle(paper.dark ? Color.white.opacity(0.94) : Theme.cardTextPrimary)
          .lineSpacing(paper.dark ? 1.5 : 0.5).lineLimit(nil)
          .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
          .frame(width: proxy.size.width, alignment: .topLeading)
      }
    }
    .clipped()
    .mask(
      LinearGradient(
        stops: [
          .init(color: .black, location: 0.84), .init(color: .black.opacity(0.12), location: 1),
        ], startPoint: .top, endPoint: .bottom))
  }
}
