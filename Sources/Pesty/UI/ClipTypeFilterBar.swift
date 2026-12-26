import SwiftUI

/// The Paste Bar's always-visible content-type filter: one click narrows the
/// strip to a single `ClipCategory`, which is the fastest answer to "where is that
/// screenshot I copied?".
///
/// It lives in its own row under the top chrome rather than inside it, so the
/// search field, pinboard tabs, bulk-delete and undo controls keep the widths
/// they had. Like the pinboard tabs it scrolls horizontally on narrow displays.
struct ClipTypeFilterBar: View {
    @Bindable private var store = ClipboardStore.shared

    private var filterDescription: String {
        store.typeFilter.map { String(localized: "\($0.label)") } ?? String(localized: "Tất cả loại nội dung")
    }

    var body: some View {
        // Counts are computed once per body evaluation; each chip reads from
        // this dictionary instead of recomputing the whole collection.
        let counts = store.typeCounts
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ClipTypeFilterChip(
                    title: String(localized: "Tất cả"),
                    icon: "line.3.horizontal.decrease.circle",
                    accent: Theme.selection,
                    selected: store.typeFilter == nil,
                    enabled: true,
                    help: String(localized: "Hiện tất cả các loại nội dung (⌘⇧F để chuyển bộ lọc)"),
                    accessibilityLabel: String(localized: "Tất cả loại nội dung"),
                    accessibilityHint: String(localized: "Hiện tất cả các loại nội dung")) {
                    store.pickingApps = false
                    AppController.shared.focusCards()
                    store.typeFilter = nil
                }

                ForEach(ClipCategory.allCases, id: \.self) { type in
                    let count = counts[type, default: 0]
                    ClipTypeFilterChip(
                        title: type.label,
                        icon: type.symbol,
                        accent: type.accent,
                        selected: store.typeFilter == type,
                        // A selected chip stays enabled even when its last clip
                        // was deleted or the pinboard changed underneath it, so
                        // a stranded filter can always be tapped off again.
                        enabled: count > 0 || store.typeFilter == type,
                        help: helpText(for: type, count: count),
                        accessibilityLabel: String(localized: "Chỉ hiện \(type.label.lowercased())"),
                        accessibilityHint: count > 0 || store.typeFilter == type
                            ? String(localized: "Chỉ hiện \(type.label.lowercased())")
                            : String(localized: "Chưa có mục nào thuộc loại này")) {
                        // Clicking the selected type again returns to All, so
                        // the filter can be dismissed without aiming at a
                        // second chip.
                        store.pickingApps = false
                        AppController.shared.focusCards()
                        store.typeFilter = store.typeFilter == type ? nil : type
                    }
                }
                AppFilters()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 3)
        }
        .frame(height: 32)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Bộ lọc loại nội dung")
        .accessibilityValue(filterDescription)
    }

    private func helpText(for type: ClipCategory, count: Int) -> String {
        let availability = count > 0
            ? String(localized: "Chỉ hiện \(type.label.lowercased()) (\(count))")
            : String(localized: "Chưa có \(type.label.lowercased()) trong bảng này")
        return availability
    }
}

/// A single filter pill. Selected chips keep the bar's established
/// white-pill style (the same one PinboardTabs uses) and borrow the type's
/// accent for the icon and border only - filling the pill with the accent
/// would leave white 12pt text below readable contrast for the lighter,
/// warmer type colors.
private struct ClipTypeFilterChip: View {
    let title: String
    let icon: String
    let accent: Color
    let selected: Bool
    let enabled: Bool
    let help: String
    let accessibilityLabel: String
    let accessibilityHint: String
    let action: () -> Void

    @CPState private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(selected ? accent : Theme.chromeTextSecondary)
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .foregroundStyle(selected ? Theme.chromeTextPrimary : Theme.chromeTextSecondary)
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(background, in: Capsule())
            .background(Color(nsColor: .windowBackgroundColor).opacity(selected ? 0.65 : 0.36), in: Capsule())
            .modifier(FilterLens())
            .overlay {
                Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.64), .clear, .black.opacity(0.10)], startPoint: .top, endPoint: .bottom), lineWidth: 0.85)
            }
            .overlay {
                Capsule().strokeBorder(borderColor, lineWidth: selected ? 1.5 : 0.5)
            }
            .opacity(enabled ? 1 : 0.79)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .fixedSize()
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(accessibilityHint)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .animation(.easeOut(duration: 0.15), value: selected)
    }

    private var background: Color {
        if selected { return Color.primary.opacity(0.09) }
        if hovering && enabled { return Theme.pillSelected.opacity(0.7) }
        return Theme.pillBG
    }

    private var borderColor: Color {
        selected ? accent.opacity(0.95) : Color.black.opacity(0.10)
    }
}
