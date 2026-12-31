import SwiftUI

struct BarView: View {
    let searchBridge: BarSearchFieldBridge
    @CPState private var trackingStrip = false
    @Bindable private var store = ClipboardStore.shared
    @Bindable private var settings = Settings.shared

    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduced
    private var searchIsActive: Bool {
        store.barInputMode == .search || !store.searchText.isEmpty
    }

    private var searchTextBinding: Binding<String> {
        Binding(
            get: { store.searchText },
            set: { AppController.shared.updateBarSearchText($0) }
        )
    }

    var body: some View {
        ZStack {
            panelBackground
        }
        .overlay(alignment: .top) {
            VStack(spacing: 0) {
                topBar
                if store.pickingApps { AppPicker() } else { strip }
            }
        }
        .overlay(alignment: settings.panelEdge == .top ? .bottom : .top) {
            if !vertical {
            BarResizeHandle(
                accessibilityValue: CGFloat(settings.barHeight),
                onBegin: AppController.shared.beginBarResize,
                onChange: AppController.shared.updateBarResize,
                onEnd: AppController.shared.endBarResize,
                onCancel: AppController.shared.cancelBarResize,
                onAccessibilityAdjustment: AppController.shared.adjustBarHeight)
            }
        }
        .clipShape(RoundedCorners(radius: Theme.cornerRadius, corners: corners))
        .environment(\.colorScheme, settings.liquidGlass && settings.glassTransparency > 0 && !reduced ? .dark : systemScheme)
        .ignoresSafeArea()
    }

    private var vertical: Bool { settings.panelEdge.vertical }
    private var corners: RectCorner {
        switch settings.panelEdge {
        case .bottom: return [.topLeft, .topRight]
        case .top: return [.bottomLeft, .bottomRight]
        case .left: return [.topRight, .bottomRight]
        case .right: return [.topLeft, .bottomLeft]
        }
    }
    private var attachedEdge: Edge.Set {
        switch settings.panelEdge {
        case .bottom: return .bottom
        case .top: return .top
        case .left: return .leading
        case .right: return .trailing
        }
    }
    private var panelBackground: some View {
        CPBackdrop()
            .padding(attachedEdge, -Theme.cornerRadius)
    }

    private var topBar: some View {
        HStack(spacing: 6) {
            // The two builds sync through different systems: the App Store build uses
            // CloudKit, everything else uses iCloud Drive. Gate the button on whichever
            // one this build actually drives.
            #if MAS
            if settings.cloudKitSync { syncButton }
            #else
            if settings.iCloudSync { syncButton }
            #endif
            searchIndicator
            if !vertical || !searchIsActive { ClipTypeFilterBar() }
            if vertical && searchIsActive { Spacer(minLength: 0) }
            if !vertical && store.multiSelectedIDs.count > 1 {
                bulkDeleteButton
            }
            if !vertical && store.hasUndoableDeletion {
                undoButton
            }
            moreMenu
        }
        .padding(.horizontal, vertical ? 10 : 16)
        .frame(height: 54)
    }

    private var syncButton: some View {
        Button {
            AppController.shared.toggleICloudSync()
        } label: {
            Image(systemName: settings.iCloudSync ? "checkmark.icloud.fill" : "arrow.triangle.2.circlepath")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(settings.iCloudSync ? Theme.selection : Theme.chromeTextSecondary)
        }
        .buttonStyle(.plain)
        .help(settings.iCloudSync ? "Đang đồng bộ iCloud" : "Bật đồng bộ iCloud")
    }

    private var searchIndicator: some View {
        HStack(spacing: searchIsActive ? 6 : 0) {
            Button {
                store.pickingApps = false
                store.barInputMode = .search
                _ = searchBridge.focusAtEnd()
            } label: {
                Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(searchIsActive ? Theme.chromeTextPrimary : Theme.chromeTextSecondary)
                .frame(width:22,height:26)
                .contentShape(Rectangle())
            }.buttonStyle(.plain).focusEffectDisabled().accessibilityLabel("Tìm trong bảng nhớ tạm")

            // Kept mounted even in the compact state: the key monitor can
            // focus it synchronously and return the same first key event, so
            // type-anywhere search never loses a character.
            NativeBarSearchField(
                text: searchTextBinding,
                bridge: searchBridge,
                onBegin: { AppController.shared.setBarSearchEditing(true) },
                onEnd: { AppController.shared.setBarSearchEditing(false) },
                onSubmit: { AppController.shared.pasteSelected() },
                onCancel: { AppController.shared.cancelBarSearchOrHide() },
                onMoveSelection: { store.moveSelection(by: vertical ? -$0 : $0) }
            )
            .frame(minWidth: searchIsActive ? 120 : 0,
                   idealWidth: searchIsActive ? 180 : 0,
                   maxWidth: searchIsActive ? 260 : 0,
                   alignment: .leading)
            .opacity(searchIsActive ? 1 : 0)
            .allowsHitTesting(searchIsActive)
            .accessibilityHidden(!searchIsActive)

            if searchIsActive {
                Button {
                    AppController.shared.clearBarSearch()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12)).foregroundStyle(Theme.chromeTextTertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Xóa nội dung tìm kiếm")
            }
        }
        .padding(.horizontal, searchIsActive ? 10 : 5)
        .frame(height: 30)
        .modifier(FloatingLens(selected: searchIsActive, hovering: false))
        // Without this, the search field competes for space with the
        // filter ScrollView in the same HStack and can get squeezed
        // below its intended width — an active query needs to keep its
        // requested width over the (infinitely flexible) tab strip.
        .layoutPriority(searchIsActive ? 2 : 0)
        .animation(.easeOut(duration: 0.15), value: searchIsActive)
    }

    private var bulkDeleteButton: some View {
        let count = store.multiSelectedIDs.count
        return Button(role: .destructive) {
            AppController.shared.deleteEffectiveSelection()
        } label: {
            Label("Xóa \(count)", systemImage: "trash")
                .font(.system(size: 12.5, weight: .medium))
                .lineLimit(1)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .fixedSize()
        .help("Xóa \(count) mục đã chọn (⌘⌫)")
        .accessibilityLabel("Xóa \(count) mục đã chọn")
    }

    private var undoButton: some View {
        Button {
            store.undoLastDelete()
        } label: {
            Label("Hoàn tác", systemImage: "arrow.uturn.backward")
                .font(.system(size: 12.5, weight: .medium))
                .lineLimit(1)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .fixedSize()
        .help("Hoàn tác lần xóa gần nhất trong vòng 5 phút (⌘Z)")
        .accessibilityLabel("Hoàn tác lần xóa gần nhất")
    }

    private var moreMenu: some View {
        Menu {
            PinboardTabs()
            if vertical {
                if store.multiSelectedIDs.count > 1 { bulkDeleteButton }
                if store.hasUndoableDeletion { undoButton }
            }
            Button { AppController.shared.showSettings() } label: {
                Label("Cài đặt…", systemImage: "gearshape")
            }
            Button { store.cycleTypeFilter() } label: {
                Label("Chuyển bộ lọc loại nội dung", systemImage: "line.3.horizontal.decrease.circle")
            }
            Button { store.clearHistory() } label: {
                Label("Xóa lịch sử", systemImage: "trash")
            }
            Divider()
            Button { NSApp.terminate(nil) } label: {
                Label("Thoát Sixtwo Stash", systemImage: "power")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.chromeTextSecondary)
                .frame(width: 30, height: 30)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 34)
        .fixedSize()
    }

    /// Identifies the padded scroll content, so a presentation reset can land
    /// on the strip's natural resting offset - anchoring the first card's
    /// leading edge instead would scroll the horizontal inset out of view.
    private static let stripStartID = "stripStart"

    private var sideHeight: CGFloat { max(205, settings.barHeight - 124) }

    private func card(_ item: ClipItem, index: Int) -> some View {
        ClipCardView(item:item, index:index, selected:store.isSelected(item.id))
            .frame(height: vertical ? sideHeight : nil)
            .id(item.id)
            .transition(.asymmetric(insertion:.scale(scale:0.92).combined(with:.opacity), removal:.opacity))
    }

    @ViewBuilder private var cards: some View {
        let items = store.stripItems
        if vertical {
            LazyVStack(spacing: Theme.cardSpacing) {
                ForEach(items.enumerated().reversed(), id: \.element.id) { index, item in
                    card(item, index:index)
                }
            }
            .padding(.vertical, 16)
            .frame(maxWidth:.infinity)
        } else {
            LazyHStack(spacing: Theme.cardSpacing) {
                ForEach(items.enumerated(), id: \.element.id) { index, item in
                    card(item, index:index)
                }
            }
            .padding(.horizontal, Theme.cardStripHorizontalPadding)
            .padding(.top, 8)
            .padding(.bottom, 22)
        }
    }

    private var strip: some View {
        ScrollViewReader { proxy in
            ScrollView(vertical ? .vertical : .horizontal, showsIndicators: false) {
                cards
                .animation(reduceMotion || !store.searchText.isEmpty ? nil : .spring(response: 0.28, dampingFraction: 0.88), value: store.stripItems.count)
                .id(Self.stripStartID)
            }
            .defaultScrollAnchor(vertical ? .bottom : .leading, for: .initialOffset)
            .defaultScrollAnchor(vertical ? .bottom : .leading, for: .alignment)
            .onScrollPhaseChange { _, phase in
                trackingStrip = phase == .interacting || phase == .decelerating
            }
            .onScrollGeometryChange(for: CGRect.self) { geometry in
                geometry.visibleRect
            } action: { _, rect in
                guard store.pendingRows == nil, trackingStrip, !store.selectionLocked, store.multiSelectedIDs.isEmpty, store.barInputMode == .cards,
                      let window=NSApp.keyWindow, window is BarPanel else {return}
                let items=store.visibleItems
                guard !items.isEmpty else{return}
                let cursor = window.mouseLocationOutsideOfEventStream
                let anchor = cursor.y >= 0 && cursor.y < window.frame.height-54 ? cursor.x : rect.width/2
                let stride = Theme.cardWidth + Theme.cardSpacing
                let index: Int
                if vertical {
                    let y = cursor.y >= 0 && cursor.y < rect.height ? cursor.y : rect.height/2
                    let fromTop = (rect.maxY - y - 16 + Theme.cardSpacing/2) / (sideHeight + Theme.cardSpacing)
                    index = items.count - 1 - Int(floor(fromTop))
                } else {
                    index = Int(floor((rect.minX + anchor - Theme.cardStripHorizontalPadding + Theme.cardSpacing/2)/stride))
                }
                let item=items[min(max(index,0),items.count-1)]
                store.previewCard(item.id)
            }
            .onChange(of: store.barPresentationToken) { _, _ in
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    proxy.scrollTo(Self.stripStartID, anchor: vertical ? .bottom : .leading)
                }
            }
            .onChange(of: store.selectedID) { _, id in
                guard let id, !store.selectionIsPointerDriven else { return }
                scrollToSelected(id, proxy: proxy)
            }
            .onChange(of: settings.selectedClipPosition) { _, _ in
                guard let id = store.selectedID else { return }
                scrollToSelected(id, proxy: proxy)
            }
            .allowsHitTesting(store.pendingRows == nil)
            .accessibilityHidden(store.pendingRows != nil)
            .overlay {
                if store.pendingRows != nil {
                    ProgressView().controlSize(.small).padding(10)
                        .background(.regularMaterial, in: Circle())
                        .accessibilityLabel("Đang tìm kiếm")
                } else if store.visibleItems.isEmpty {
                    emptyState
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    /// The anchor preference decides whether the strip parks the selected
    /// card centered or against the right edge, Paste-style.
    private func scrollToSelected(_ id: UUID, proxy: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
            proxy.scrollTo(id, anchor: settings.selectedClipPosition == .rightEdge ? (vertical ? .bottom : .trailing) : .center)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: emptyStateSymbol)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(Theme.chromeTextTertiary)
            Text(emptyStateMessage)
                .font(.system(size: 13))
                .foregroundStyle(Theme.chromeTextSecondary)
            if store.typeFilter != nil, !store.sourceItems.isEmpty {
                Button {
                    store.typeFilter = nil
                } label: {
                    Label("Bỏ lọc theo loại", systemImage: "line.3.horizontal.decrease.circle")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Hiện lại tất cả các loại nội dung")
            }
        }
    }

    private var emptyStateSymbol: String {
        if store.searchText.isEmpty, store.typeFilter != nil, !store.sourceItems.isEmpty {
            return "line.3.horizontal.decrease.circle"
        }
        return store.searchText.isEmpty ? "doc.on.clipboard" : "magnifyingglass"
    }

    private var emptyStateMessage: String {
        if !store.activeApps.isEmpty && store.sourceItems.isEmpty { return "Chưa có nội dung từ các ứng dụng đã chọn" }
        let query = store.searchText
        let filteredType = store.typeFilter
        if !query.isEmpty {
            if let filteredType {
                return String(localized: "Không tìm thấy \(filteredType.label.lowercased()) khớp với “\(query)”")
            }
            return String(localized: "Không có kết quả cho “\(query)”")
        }
        // A filter can only narrow a collection that has clips; when everything
        // is gone, "Chưa có nội dung nào được sao chép" is the truthful state.
        if let filteredType, !store.sourceItems.isEmpty {
            return String(localized: "Chưa có \(filteredType.label.lowercased()) trong bảng này")
        }
        return String(localized: "Chưa có nội dung nào được sao chép")
    }
}

struct RoundedCorners: Shape {
    var radius: CGFloat
    var corners: RectCorner

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let tl = corners.contains(.topLeft) ? radius : 0
        let tr = corners.contains(.topRight) ? radius : 0
        let bl = corners.contains(.bottomLeft) ? radius : 0
        let br = corners.contains(.bottomRight) ? radius : 0
        p.move(to: CGPoint(x: rect.minX + tl, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - tr, y: rect.minY))
        p.addArc(center: CGPoint(x: rect.maxX - tr, y: rect.minY + tr), radius: tr,
                 startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - br))
        p.addArc(center: CGPoint(x: rect.maxX - br, y: rect.maxY - br), radius: br,
                 startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: rect.minX + bl, y: rect.maxY))
        p.addArc(center: CGPoint(x: rect.minX + bl, y: rect.maxY - bl), radius: bl,
                 startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + tl))
        p.addArc(center: CGPoint(x: rect.minX + tl, y: rect.minY + tl), radius: tl,
                 startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        p.closeSubpath()
        return p
    }
}

struct RectCorner: OptionSet {
    let rawValue: Int
    static let topLeft = RectCorner(rawValue: 1 << 0)
    static let topRight = RectCorner(rawValue: 1 << 1)
    static let bottomLeft = RectCorner(rawValue: 1 << 2)
    static let bottomRight = RectCorner(rawValue: 1 << 3)
}
