import SwiftUI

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
            HStack(spacing: 8) {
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
            .padding(.horizontal, 3)
            .padding(.vertical, 6)
        }
        .frame(height: 42)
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
            .frame(height: 30)
            .modifier(FloatingLens(selected: selected, hovering: hovering && enabled))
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

}

struct FloatingLens: ViewModifier {
    let selected: Bool
    let hovering: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduce
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26, *), !reduce, Settings.shared.liquidGlass, Settings.shared.glassTransparency > 0 {
            content
                .background {
                    Capsule().fill(selected ? Color.black.opacity(0.18) : Color.white.opacity(hovering ? 0.12 : 0.04))
                        .glassEffect(.regular.interactive(), in: Capsule())
                        .shadow(color: .black.opacity(0.20), radius: 2, y: 2)
                        .allowsHitTesting(false)
                }
                .overlay {
                    Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.36), .clear, .white.opacity(selected ? 0.72 : 0.38)], startPoint: .top, endPoint: .bottom), lineWidth: 0.85)
                        .allowsHitTesting(false)
                }
        } else {
            content.background(Color(nsColor:.controlBackgroundColor), in: Capsule())
                .overlay(Capsule().strokeBorder(selected ? Theme.selection : Color.primary.opacity(hovering ? 0.36 : 0.16),lineWidth: selected ? 1.5 : 1))
        }
    }
}
