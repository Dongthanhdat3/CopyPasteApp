import AppKit

enum TableClip {
  static func spreadsheet(_ bundle: String?) -> Bool {
    ["com.microsoft.excel", "com.apple.iwork.numbers", "org.libreoffice.script.calc"].contains(
      bundle?.lowercased() ?? "")
  }

  static func looksTabular(_ text: String, from bundle: String?) -> Bool {
    let sample = text.prefix(8192)
    if spreadsheet(bundle) {
      return sample.contains("\t") || sample.dropLast().contains(where: \.isNewline)
    }
    guard sample.contains("\t") else { return false }
    let lines = sample.split(maxSplits: 2, whereSeparator: \.isNewline)
    guard lines.count >= 2, !lines[0].hasPrefix("\t"), !lines[1].hasPrefix("\t") else {
      return false
    }
    let width = lines[0].utf8.filter { $0 == 9 }.count
    return width > 0 && lines[1].utf8.filter { $0 == 9 }.count == width
  }

  static func tableMarkup(_ data: Data?) -> Bool {
    guard let data else { return false }
    return data.range(of: Data("<table".utf8)) != nil || data.range(of: Data("<TABLE".utf8)) != nil
  }

  static func tableRTF(_ data: Data?) -> Bool {
    guard let data else { return false }
    return data.range(of: Data("\\trowd".utf8)) != nil
      || data.range(of: Data("\\intbl".utf8)) != nil
  }

  // Preserve the original HTML/RTF verbatim. Only extract a text alternative
  // for providers with no TSV. Do not import remote HTML into a WebView.
  static func plain(_ html: Data) -> String? {
    let source = String(decoding: html, as: UTF8.self)
    let pattern = try! NSRegularExpression(
      pattern: #"(?is)<t[dh]\b[^>]*>(.*?)</t[dh]\s*>|</tr\s*>"#)
    var rows = [String]()
    var cells = [String]()
    pattern.enumerateMatches(in: source, range: NSRange(source.startIndex..., in: source)) {
      match, _, _ in
      guard let match else { return }
      if let r = Range(match.range(at: 1), in: source) {
        let value = String(source[r]).replacingOccurrences(
          of: "<[^>]+>", with: "", options: .regularExpression)
        cells.append(PreviewText.decoded(value).trimmingCharacters(in: .whitespacesAndNewlines))
      } else if !cells.isEmpty {
        rows.append(cells.joined(separator: "\t"))
        cells.removeAll(keepingCapacity: true)
      }
    }
    if !cells.isEmpty { rows.append(cells.joined(separator: "\t")) }
    return rows.isEmpty ? nil : rows.joined(separator: "\n")
  }

  // Keep empty leading/trailing cells, blank rows and embedded line breaks
  // in quoted fields. Only the preview is bounded to the visible grid.
  static func rows(_ text: String, limit: Int = .max, columns: Int = .max) -> [[String]] {
    var rows = [[String]]()
    var row = [String]()
    var cell = ""
    var quoted = false
    var quoteEnd = false
    var atStart = true
    var ended = false
    func finishCell() {
      if row.count < columns { row.append(cell) }
      cell = ""
      atStart = true
      quoteEnd = false
      quoted = false
    }
    for ch in text {
      ended = false
      if ch == "\"" && (atStart || quoted || quoteEnd) {
        if quoteEnd { cell.append(ch) }
        quoteEnd = quoted
        quoted.toggle()
      } else if !quoted && (ch == "\t" || ch.isNewline) {
        finishCell()
        if ch.isNewline {
          rows.append(row)
          if rows.count >= limit { return rows }
          row = []
          ended = true
        }
        continue
      } else if row.count < columns {
        cell.append(ch)
        quoteEnd = false
      }
      atStart = false
    }
    if !ended {
      finishCell()
      rows.append(row)
    }
    return rows
  }

  // Count rows in constant space, including quoted multiline cells.
  static func dimensions(_ text: String) -> (rows: Int, columns: Int) {
    var rows = 0
    var width = 1
    var columns = 1
    var fresh = true
    var quoted = false
    var afterQuote = false
    var lastCR = false
    var ended = false
    for byte in text.utf8 {
      if lastCR && byte == 10 {
        lastCR = false
        continue
      }
      lastCR = false
      ended = false
      if byte == 34 && (fresh || quoted || afterQuote) {
        afterQuote = quoted
        quoted.toggle()
        fresh = false
      } else if !quoted && (byte == 9 || byte == 10 || byte == 13) {
        if byte == 9 {
          width += 1
          columns = max(width, columns)
        } else {
          width = 1
          rows += 1
          ended = true
          lastCR = byte == 13
        }
        fresh = true
        afterQuote = false
      } else {
        fresh = false
        afterQuote = false
      }
    }
    return (rows + (ended ? 0 : 1), columns)
  }

  static func html(for text: String) -> Data {
    var body =
      "<html><head><meta charset=\"utf-8\"></head><body><table border=\"1\" cellspacing=\"0\">"
    for row in rows(text) {
      body += "<tr>"
      for value in row {
        let s = value.replacingOccurrences(of: "&", with: "&amp;")
          .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
          .replacingOccurrences(of: "\n", with: "<br>")
        body += "<td>" + s + "</td>"
      }
      body += "</tr>"
    }
    return Data((body + "</table></body></html>").utf8)
  }

  // All output paths advertise cells, never the bitmap/PDF offered alongside them.
  static func formats(_ clip: ClipItem) -> [(NSPasteboard.PasteboardType, Data)] {
    let text = clip.text ?? ""
    let tsv = Data(text.utf8)
    var values: [(NSPasteboard.PasteboardType, Data)] = []
    if let html = clip.htmlData, tableMarkup(html) { values.append((.html, html)) }
    if let rtf = clip.rtfData, tableRTF(rtf) { values.append((.rtf, rtf)) }
    if values.isEmpty, tsv.count <= 4 * 1024 * 1024 { values.append((.html, html(for: text))) }
    values.append((.tabularText, tsv))
    values.append((.string, tsv))
    return values
  }
}

enum PreviewText {
  static let entities = try! NSRegularExpression(
    pattern: #"&(#x[0-9a-fA-F]{1,6}|#\d{1,7}|[a-zA-Z]{2,9});"#, options: .caseInsensitive)
  static let named = [
    "amp": "&", "quot": "\"", "apos": "'", "lt": "<", "gt": ">", "nbsp": " ", "ndash": "–",
    "mdash": "—", "hellip": "…", "rsquo": "’", "lsquo": "‘", "ldquo": "“", "rdquo": "”",
  ]
  static func decoded(_ raw: String) -> String {
    guard raw.contains("&") else { return raw }
    let str = raw as NSString
    var result = ""
    var tail = 0
    entities.enumerateMatches(in: raw, range: NSRange(location: 0, length: str.length)) { m, _, _ in
      guard let m else { return }
      let token = str.substring(with: m.range(at: 1)).lowercased()
      var replacement = named[token]
      let hex = token.hasPrefix("#x")
      if token.hasPrefix("#"), let n = UInt32(token.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10),
        n >= 32, let scalar = UnicodeScalar(n)
      {
        replacement = String(scalar)
      }
      guard let replacement else { return }
      result +=
        str.substring(with: NSRange(location: tail, length: m.range.location - tail)) + replacement
      tail = NSMaxRange(m.range)
    }
    return result + str.substring(from: tail)
  }
}
