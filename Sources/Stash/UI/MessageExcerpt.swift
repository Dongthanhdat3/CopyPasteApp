import SwiftUI

// Presentation only. Work on a bounded excerpt, never fetch mail or conversations.
struct MessageExcerpt: Equatable {
  enum Kind { case mail, chat }
  let kind: Kind
  let context: String
  let title: String
  let excerpt: String

  static func read(_ item: ClipItem) -> MessageExcerpt? {
    guard [.richText, .text].contains(item.type), let text = item.text, !text.isEmpty else {
      return nil
    }
    let source = item.sourceBundleID?.lowercased() ?? ""
    let body = String(text.prefix(1200)).trimmingCharacters(in: .whitespacesAndNewlines)
    let lower = body.prefix(320).lowercased()
    let hint =
      item.htmlData.map { String(decoding: $0.prefix(2400), as: UTF8.self).lowercased() } ?? ""
    let mail =
      item.messageSource == "mail"
      || [
        "com.apple.mail", "com.microsoft.outlook", "com.readdle.smartemail-mac", "com.google.gmail",
        "org.mozilla.thunderbird",
      ].contains(source)
    let mailHeader = ["subject:", "from:", "chủ đề:", "tiêu đề:", "từ:", "người gửi:"]
    let address =
      body.utf8.count <= 254 && body.contains("@")
      && body.range(
        of: #"^(?:mailto:)?[^\s@<>]+@[^\s@<>]+\.[^\s@<>]+$"#, options: .regularExpression) != nil
    let isMail =
      mail || address || hint.contains("gmail_quote") || hint.contains("gmail_signature")
      || (mailHeader.contains(where: lower.hasPrefix)
        && (lower.contains("@") || lower.contains("\n")))
    let lines = body.split(whereSeparator: \.isNewline)
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    guard let first = lines.first else { return nil }
    if isMail {
      func field(_ names: [String]) -> String? {
        guard
          let line = lines.prefix(8).first(where: { line in
            names.contains(where: line.lowercased().hasPrefix)
          }),
          let split = line.firstIndex(of: ":")
        else { return nil }
        return line[line.index(after: split)...].trimmingCharacters(in: .whitespaces)
      }
      let sender = field(["from:", "người gửi:", "từ:"])
      let subject = field(["subject:", "chủ đề:", "tiêu đề:"])
      let rest = lines.filter { line in
        !(mailHeader + ["to:", "đến:", "date:", "sent:"]).contains(
          where: line.lowercased().hasPrefix)
      }
      let title = subject ?? rest.first ?? sender ?? first
      let detail = (subject == nil ? Array(rest.dropFirst()) : rest).joined(separator: "\n")
      return Self(
        kind: .mail, context: sender ?? (address ? "Địa chỉ email" : "Thư điện tử"),
        title: title, excerpt: detail)
    }

    let speaker = [
      "chatgpt:", "gemini:", "claude:", "assistant:", "user:", "you said:", "bạn đã nói:",
      "chatgpt said:",
    ]
    let label: String
    if let provider = item.messageSource, provider != "mail" {
      label = provider
    } else if source == "com.openai.chat" || source.contains("chatgpt")
      || hint.contains("data-message-author-role") || hint.contains("chatgpt.com/")
      || lower.hasPrefix("chatgpt:") || lower.hasPrefix("chatgpt said:")
    {
      label = "ChatGPT"
    } else if source.contains("gemini") || hint.contains("gemini.google.com")
      || hint.contains("model-response") || lower.hasPrefix("gemini:")
    {
      label = "Gemini"
    } else if source.contains("claude") || hint.contains("claude.ai") || lower.hasPrefix("claude:")
    {
      label = "Claude"
    } else if [
      "com.apple.ichat", "com.tinyspeck.slackmacgap", "ru.keepcoder.telegram",
      "com.whatsapp.whatsapp", "com.microsoft.teams2", "com.hnc.discord",
    ].contains(source) || speaker.contains(where: lower.hasPrefix) {
      label = item.sourceAppName ?? "Hội thoại"
    } else if lines.count > 1
      && (first.hasPrefix("## ") || first.hasPrefix("# ")
        || (first.hasPrefix("**") && first.hasSuffix("**")))
    {
      label = "Ghi chú"
    } else {
      return nil
    }
    var pieces = lines
    if let prefix = speaker.first(where: first.lowercased().hasPrefix) {
      pieces[0] = String(first.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
      if pieces[0].isEmpty { pieces.removeFirst() }
    }
    let title = pieces.first ?? first
    let heading = title.trimmingCharacters(in: CharacterSet(charactersIn: "#* "))
    let sample = String(heading.prefix(66))
    let rest = [String(heading.dropFirst(sample.count))] + pieces.dropFirst()
    return Self(
      kind: .chat, context: label, title: sample,
      excerpt: rest.filter { !$0.isEmpty }
        .joined(separator: "\n").replacingOccurrences(of: "**", with: ""))
  }
}

struct MessageThumbnail: View {
  let message: MessageExcerpt
  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      Label(
        message.context,
        systemImage: message.kind == .mail
          ? "envelope.fill" : "bubble.left.and.text.bubble.right.fill"
      )
      .font(.system(size: 11, weight: .medium)).lineLimit(1)
      .foregroundStyle(Theme.cardTextSecondary)
      Text(message.title).font(.system(size: 15, weight: .semibold))
        .lineLimit(message.excerpt.isEmpty ? 5 : 2)
      if !message.excerpt.isEmpty {
        Text(message.excerpt).font(.system(size: 13)).lineSpacing(1)
      }
    }
    .foregroundStyle(Theme.cardTextPrimary).multilineTextAlignment(.leading)
    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .topLeading)
  }
}
