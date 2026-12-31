import SwiftUI

struct PinboardTabs: View {
    @Bindable private var store = ClipboardStore.shared

    var body: some View {
        Menu("Bảng ghim") {
            Button("Lịch sử sao chép") {
                store.pickingApps = false; store.source = .history; store.selectFirst()
            }
            ForEach(store.pinboards) { board in
                Menu(board.name) {
                    Button("Mở") {
                        store.pickingApps = false; store.source = .pinboard(board.id); store.selectFirst()
                    }
                    Button("Đổi tên…") { rename(board) }
                    Button("Xóa bảng ghim", role: .destructive) { store.deletePinboard(board.id) }
                }
            }
            Divider()
            Button("Tạo bảng ghim…", action: addPinboard)
        }
    }

    private func addPinboard() {
        let board = store.addPinboard(name: String(localized: "Bảng ghim mới"))
        store.source = .pinboard(board.id)
    }

    private func rename(_ board: Pinboard) {
        if let name = TextPrompt.run(title: String(localized: "Đổi tên bảng ghim"),
                                     message: String(localized: "Nhập tên mới"),
                                     defaultValue: board.name) {
            store.renamePinboard(board.id, to: name)
        }
    }
}

@MainActor
enum TextPrompt {
    static func run(title: String, message: String, defaultValue: String = "") -> String? {
        AppController.shared.suppressAutoHide = true
        defer { AppController.shared.suppressAutoHide = false }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: String(localized: "Đồng ý"))
        alert.addButton(withTitle: String(localized: "Hủy"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = defaultValue
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else { return nil }
        let v = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return v.isEmpty ? nil : v
    }
}
