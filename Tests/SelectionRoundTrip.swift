import AppKit

// Uses named, disposable pasteboards. Compile in place of Main.swift.
@main struct SelectionRoundTrip {
  @MainActor static func main() throws {
    let table = "<TaBlE><tr><th>A</th><th>B</th></tr><tr><td>1</td><td>2</td></tr></TaBlE>"
    let cells = "A\tB\n1\t2"
    let intro = "<p><strong>Đầu</strong></p>"
    let end = "<p>Cuối</p>"
    @MainActor func check(_ expected: ClipType, _ text: String?, _ markup: String?,
                          tsv: String? = nil, fallback: String? = nil, rtf: Data? = nil) throws {
      let input = NSPasteboard.withUniqueName(), output = NSPasteboard.withUniqueName()
      defer { input.releaseGlobally(); output.releaseGlobally() }
      input.setString("com.brave.Browser", forType: .init("org.nspasteboard.source"))
      if let text { input.setString(text, forType: .string) }
      if let markup { input.setData(Data(markup.utf8), forType: .html) }
      if let rtf { input.setData(rtf, forType: .rtf) }
      if let tsv { input.setString(tsv, forType: .tabularText) }
      let captured = ClipboardMonitor(pasteboard: input).makeItem()!
      let clip = try JSONDecoder().decode(ClipItem.self, from: JSONEncoder().encode(captured))
      precondition(clip.type == expected, "expected \(expected), got \(clip.type)")
      precondition((ClipPaper.choose(clip) == .table) == (expected == .table))
      PasteService.copy(ClipComposer.steps(for: [clip]), to: output)
      precondition(output.string(forType: .string) == (fallback ?? text), "\(clip.text ?? "nil")")
      if let markup { precondition(output.data(forType: .html) == Data(markup.utf8)) }
      if let rtf { precondition(output.data(forType: .rtf) == rtf) }
      if expected == .richText { precondition(output.data(forType: .tabularText) == nil) }
      print("PASS", expected, clip.text ?? "")
    }
    let row = #"\trowd\cellx1200\cellx2400\pard\intbl A\cell B\cell\row "#
    try check(.table, "A\tB", nil, rtf: Data(("{\\rtf1\\ansi " + row + "}").utf8))
    try check(.richText, "Before\nA\tB\nAfter", nil,
              rtf: Data(("{\\rtf1\\ansi Before\\par " + row + "\\pard After\\par}").utf8))
    try check(.richText, "Đầu\n" + cells, nil, tsv: cells)
    try check(.table, cells, "<style>table{color:red}</style><!--x-->&nbsp;" + table + "<br>")
    try check(.table, nil, table, fallback: cells)
    try check(.table, cells, intro + "<!--StartFragment-->" + table + "<!--EndFragment-->" + end)
    try check(.text, "Đầu", "<!--StartFragment--><span>Đầu</span><!--EndFragment-->" + table)
    try check(.richText, nil, "<p>Trước &amp; sau</p>" + table + "<p>Hết.</p>",
              fallback: "Trước & sau\n" + cells + "\nHết.")
    try check(.table, cells, nil, tsv: cells)
    try check(.text, "Chỉ có chữ", nil)
    try check(.text, cells + "\nchú thích", nil)
    try check(.richText, "Đầu\n" + cells, intro + table, tsv: cells)
    try check(.richText, cells + "\nCuối", table + end)
    try check(.richText, nil, intro + table + end, tsv: cells, fallback: "Đầu\n" + cells + "\nCuối")
    try check(.richText, "Đầu\n" + cells + "\nCuối", intro + table + end,
              rtf: Data(#"{\rtf1\ansi\b Start\par A\tab B\par 1\tab 2\par End}"#.utf8))
    try check(.richText, nil, intro + table + end + table, fallback: "Đầu\n" + cells + "\nCuối\n" + cells)
  }
}
