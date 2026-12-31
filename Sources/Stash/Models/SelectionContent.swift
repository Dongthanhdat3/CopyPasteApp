import AppKit
import libxml2

// Inspect a selection without rendering HTML or changing its pasteboard bytes.
struct SelectionContent {
  var text = ""
  var cells = false
  var prose = false
  var styled = false

  private static let ignored = CharacterSet.whitespacesAndNewlines
    .union(CharacterSet(charactersIn: "\u{200b}\u{feff}\u{fffc}"))

  static func html(_ data: Data?) -> Self? {
    guard let data, !data.isEmpty, data.count < Int32.max else { return nil }
    var source = String(decoding: data, as: UTF8.self)
    if source.hasPrefix("Version:"), let start = source.firstIndex(of: "<") {
      source = String(source[start...])
    }
    // Clipboard HTML may include context before and after the selected range.
    if let start = source.range(of: "<!--StartFragment-->", options: .caseInsensitive),
       let end = source.range(of: "<!--EndFragment-->", options: .caseInsensitive,
                              range: start.upperBound..<source.endIndex) {
      source = String(source[start.upperBound..<end.lowerBound])
    }
    let options = HTML_PARSE_NONET.rawValue | HTML_PARSE_RECOVER.rawValue
      | HTML_PARSE_NOERROR.rawValue | HTML_PARSE_NOWARNING.rawValue
    guard let count = Int32(exactly: source.utf8.count) else { return nil }
    guard let doc = source.withCString({ htmlReadMemory($0, count, nil, "UTF-8", Int32(options)) })
      else { return nil }
    defer { xmlFreeDoc(doc) }
    var result = Self()
    func line() {
      if !result.text.isEmpty && !result.text.hasSuffix("\n") { result.text += "\n" }
    }
    func visit(_ first: xmlNodePtr?, inside: Bool) {
      var node = first
      var firstCell = true
      while let n = node?.pointee {
        node = n.next
        if n.type == XML_TEXT_NODE, let bytes = n.content {
          let value = String(cString: bytes)
          if value.rangeOfCharacter(from: ignored.inverted) != nil {
            if !inside { result.prose = true }
            result.text += value
          } else if value == " ", !result.text.isEmpty, !result.text.hasSuffix("\n") {
            result.text += " "
          }
          continue
        }
        guard n.type == XML_ELEMENT_NODE else { continue }
        let tag = String(cString: n.name)
        switch tag {
        case "head", "script", "style", "template", "noscript", "title": continue
        case "b","strong","i","em","u","s","h1","h2","h3","pre","code","li": result.styled = true
        case "td", "th":
          result.cells = true
          if !firstCell { result.text += "\t" }
          firstCell = false
        case "br": result.text += "\n"
        case "img" where !inside: result.prose = true
        default: break
        }
        let block = ["table","tr","div","p","li","section","h1","h2","h3"].contains(tag)
          && (!inside || tag == "tr")
        if block { line() }
        visit(n.children, inside: inside || tag == "table" || tag == "td" || tag == "th")
        if block { line() }
      }
    }
    visit(xmlDocGetRootElement(doc), inside: false)
    result.text = result.text.trimmingCharacters(in: .newlines)
    return result
  }

  static func rtf(_ data: Data?) -> Self? {
    guard TableClip.tableRTF(data), let data,
      let value = NSAttributedString(rtf: data, documentAttributes: nil) else { return nil }
    var result = Self(text: value.string)
    let string = value.string as NSString
    value.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: value.length)) {
      style, range, _ in
      let blocks = (style as? NSParagraphStyle)?.textBlocks ?? []
      if blocks.contains(where: { $0 is NSTextTableBlock }) { result.cells = true }
      else if string.substring(with: range).rangeOfCharacter(from: ignored.inverted) != nil {
        result.prose = true
      }
    }
    return result
  }
}
