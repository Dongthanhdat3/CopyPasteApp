import Combine
import SwiftUI
import AppKit

struct SettingsView:View {
    @CPState var tab=0
    private let names=["Cài đặt chung","Quyền riêng tư","Phím tắt","Giao diện","Đồng bộ","Giới thiệu"]
    private let icons=["gearshape","hand.raised","keyboard","paintpalette","icloud","info.circle"]
    var body: some View {
        HStack(spacing:0) {
            VStack(spacing:2) {
                ForEach(names.indices,id:\.self) {i in
                    Button { tab=i } label:{
                        HStack(spacing:9){
                            Image(systemName:icons[i]).font(.system(size:16)).frame(width:20)
                            Text(names[i]).font(.system(size:13,weight:.medium))
                            Spacer()
                        }.padding(.horizontal,10).frame(height:34)
                        .foregroundStyle(tab==i ? Color.white:Color.primary)
                        .background(tab==i ? Color(nsColor:.controlAccentColor):Color.clear,in:RoundedRectangle(cornerRadius:8))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).focusEffectDisabled()
                     .accessibilityAddTraits(tab == i ? .isSelected : [])
                }
                Spacer()
            }.padding(.top,48).padding(.horizontal,11).frame(width:190)
                .background(Color.primary.opacity(0.035))
            Divider()
            VStack(alignment:.leading,spacing:0) {
                Text(names[tab]).foregroundStyle(Color.primary).font(.system(size:15,weight:.semibold)).padding(.leading,21).frame(height:46)
                Group {
                    if tab == 1 { PrivacySettings() }
                    else if tab == 5 { AboutView() }
                    else { GeneralSettings(tab:tab).id(tab) }
                }.toggleStyle(.switch).controlSize(.small)
            }
        }.frame(width:720,height:548).background(Color(nsColor: .windowBackgroundColor)).ignoresSafeArea()
    }
}
private struct PrivacySettings: View {
    @Bindable private var settings = Settings.shared

    @AppStorage("saveFinderMedia") private var saveFinderMedia = true
    @AppStorage("ignoreTransient") var transient = true
    var body: some View {
        Form {
            Section {
                LabeledContent("Bỏ qua nội dung bảo mật") {Label("Luôn bật",systemImage:"lock.fill").foregroundStyle(.secondary)}
                Toggle("Giữ bản sao ảnh và video từ Finder trên máy", isOn: $saveFinderMedia)
                    .help("Giữ theo thời hạn lịch sử và các mục ghim. Tối đa 100 tệp, tổng 2 GiB mỗi lần.")
                Toggle("Bỏ qua nội dung tạm thời", isOn:$transient)
                Toggle("Bỏ qua nội dung tạo tự động",isOn:$settings.ignoreConcealed)
            }
            Section("Ứng dụng bị loại trừ") {
                Text("CP không lưu nội dung sao chép từ các ứng dụng này. Để loại trừ tiện ích mở rộng, hãy thêm trình duyệt.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if settings.ignoredSourceAppBundleIDs.isEmpty {
                    ContentUnavailableView("Chưa loại trừ ứng dụng nào",
                                           systemImage: "hand.raised",
                                           description: Text("Thêm ứng dụng để CP bỏ qua nội dung bạn sao chép từ đó."))
                        .padding(.vertical, 12)
                } else {
                    ForEach(settings.ignoredSourceAppBundleIDs, id: \.self) { bundleID in
                        ignoredAppRow(bundleID)
                    }
                }

                Button { chooseApps() } label: {
                    Label("Thêm ứng dụng…", systemImage: "plus")
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private func ignoredAppRow(_ bundleID: String) -> some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.urlForApplication(withBundleIdentifier:bundleID) == nil ? NSImage(systemSymbolName:"lock.shield",accessibilityDescription:nil)! : AppIconProvider.icon(forBundleID: bundleID))
                .resizable()
                .interpolation(.high)
                .frame(width: 28, height: 28)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(applicationName(for: bundleID))
                    .font(.system(size: 13, weight: .medium))
                Text(NSWorkspace.shared.urlForApplication(withBundleIdentifier:bundleID) == nil ? "Chưa cài đặt" : bundleID)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button { settings.removeIgnoredSourceApp(bundleID) } label: {
                Image(systemName: "minus.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Cho phép lưu nội dung từ \(applicationName(for: bundleID))")
        }
        .padding(.vertical, 4)
    }

    private func chooseApps() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Chọn ứng dụng cần loại trừ")
        panel.message = String(localized: "CP sẽ bỏ qua nội dung sao chép từ các ứng dụng bạn chọn.")
        panel.prompt = String(localized: "Thêm")
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.applicationBundle]
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let bundleID = Bundle(url: url)?.bundleIdentifier,
                  bundleID != Bundle.main.bundleIdentifier else { continue }
            settings.addIgnoredSourceApp(bundleID)
        }
    }

    private func applicationName(for bundleID: String) -> String {
        if let label = ["com.1password.1password":"1Password", "com.agilebits.onepassword7":"1Password 7", "com.bitwarden.desktop":"Bitwarden","com.apple.Passwords":"Mật khẩu"][bundleID] {return label}
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
              let bundle = Bundle(url: url) else { return bundleID }
        return (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? bundleID
    }
}

private struct GlassSettings: View {
    @Bindable private var settings = Settings.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Section("Nền bảng nhớ tạm") {
            Toggle("Liquid Glass", isOn: $settings.liquidGlass)
            HStack(spacing: 12) {
                Text("Độ trong suốt")
                Spacer()
                Slider(value: $settings.glassTransparency, in: 0...100, step: 1)
                    .frame(width: 175)
                    .accessibilityLabel("Độ trong suốt")
                    .accessibilityValue("\(Int(settings.glassTransparency))%")
                Text("\(Int(settings.glassTransparency))%")
                    .monospacedDigit().frame(width: 42, alignment: .trailing)
            }
            .disabled(!settings.liquidGlass || reduceTransparency)
            Text(reduceTransparency
                 ? "macOS đang bật Giảm độ trong suốt nên CP dùng nền đặc."
                 : "Chỉ thay đổi nền phía sau các thẻ. Nội dung thẻ luôn rõ nét.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct GeneralSettings: View {
    @ObservedObject private var login=LoginItem.shared
    let tab:Int
    @AppStorage("allowHandoff") private var allowHandoff=true
    @Bindable private var settings = Settings.shared
    var body: some View {
        Form {

        if tab==0 {
            Section {
                LabeledContent("Mở CP") { HotkeyRecorderView() }
                Text("Dùng ← → để chọn thẻ, giữ ⇧ để chọn nhiều thẻ. Nhấn ⌘V để dán hoặc ⌘C để sao chép.").foregroundStyle(.secondary)
            }
            Section("Thao tác") {
                Toggle("Phát âm thanh khi dán", isOn: $settings.playSound)
                Toggle("Phát âm thanh khi sao chép", isOn: $settings.playSoundOnCopy)
                Toggle("Mở khi đăng nhập", isOn: Binding(get:{login.enabled},set:login.set))
                LoginStatusNote()
                Toggle("Hiện CP trên thanh menu", isOn: $settings.showMenuBarIcon)
                VStack(alignment: .leading) {
                    LabeledContent("Chiều cao bảng nhớ tạm", value: String(localized: "\(Int(settings.barHeight)) pt"))
                    // The geometry owns the portable range; keep the slider in
                    // sync with it instead of repeating the numbers here.
                    Slider(value: $settings.barHeight,
                           in: BarResizeGeometry.minimumHeight...BarResizeGeometry.maximumHeight,
                           step: 10)
                    LabeledContent("Chiều rộng thẻ", value: String(localized: "\(Int(settings.cardWidth)) pt"))
                    Slider(value: $settings.cardWidth, in: 180...560, step: 4)
                }
                #if MAS
                Text("Chọn một thẻ để sao chép rồi nhấn ⌘V để dán.")
                    .font(.caption).foregroundStyle(.secondary)
                #endif
            }

            HistoryRetentionSettings()
            Section("Dữ liệu") {
                Toggle("Hỏi trước khi xóa nhiều mục", isOn: $settings.confirmBulkDelete)
                    .disabled(settings.deletePermanently)
                Toggle("Xóa vĩnh viễn", isOn: $settings.deletePermanently)
                Text("Khi bật, mục đã xóa sẽ không thể khôi phục. Khi tắt, bạn có 5 phút để hoàn tác hoặc có thể giữ Option khi xóa để xóa ngay.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Xóa lịch sử bảng nhớ tạm", role: .destructive) {
                    ClipboardStore.shared.clearHistory()
                }
            }

        } else if tab==2 {
            Section("Kích hoạt") {
                LabeledContent("Mở CP") { HotkeyRecorderView() }
            }



            Section("Dán nhanh") {
                LabeledContent("Dán các mục từ 1 đến 9") {
                    HStack(spacing: 6) {
                        modifierPicker(selection: $settings.quickPasteModifier)
                        Text("+ 1…9").foregroundStyle(.secondary)
                    }
                }
                LabeledContent("Dán dưới dạng văn bản thuần") {
                    modifierPicker(selection: $settings.plainTextModifier)
                }
                Text("Giữ thêm phím dán văn bản thuần để bỏ định dạng. Theo mặc định, ⌘⇧1 dán mục đầu tiên dưới dạng văn bản thuần. Nếu bạn chọn trùng phím, CP sẽ đổi chỗ hai phím.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }


            Section("Bảng nhớ tạm") {
                LabeledContent("Dán vào ứng dụng trước đó",value:"⌘V  /  Return")
                LabeledContent("Sao chép và đóng",value:"⌘C")
                LabeledContent("Dán văn bản thuần",value:"⇧⌘V")
                LabeledContent("Chọn thẻ",value:"←   →")
                LabeledContent("Chuyển bộ lọc loại nội dung",value:"⇧⌘F")
                LabeledContent("Tạm dừng hoặc tiếp tục",value:"⇧⌘P")
            }
        } else if tab==3 {
            GlassSettings()
            Section("Màu thẻ") {
                Picker("Bảng màu", selection: $settings.clipColorTheme) {
                    ForEach(ClipColorTheme.allCases) { theme in
                        Text(theme.title).tag(theme)
                    }
                }
                .pickerStyle(.segmented)
                Text(settings.clipColorTheme.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if settings.clipColorTheme == .accentShades {
                    ColorPicker("Màu cơ sở", selection: clipColorAccent, supportsOpacity: false)
                    HStack(spacing: 12) {
                        Text("Xem trước")
                            .foregroundStyle(.secondary)
                        HStack(spacing: 4) {
                            ForEach(Array(SourceColor.accentShades(for: settings.clipColorAccentHex).enumerated()),
                                    id: \.offset) { _, color in
                                Circle()
                                    .fill(color)
                                    .frame(width: 13, height: 13)
                            }
                        }
                        .accessibilityLabel("Mười sắc độ của màu đã chọn")
                    }
                    Text("CP dùng một trong mười sắc độ cho mỗi ứng dụng để bạn dễ nhận ra nguồn của thẻ.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

        } else {
            Section("Bảng nhớ tạm chung") {
                Toggle("Nhận từ thiết bị Apple ở gần",isOn:$allowHandoff)
                HStack {
                    Image(nsImage:AppIconProvider.icon(forBundleID:SourceDirectory.phone)).resizable().frame(width:44,height:44)
                    Text("Đăng nhập cùng Tài khoản Apple và bật Handoff, Wi-Fi cùng Bluetooth. Nội dung từ thiết bị khác được gắn nhãn Phản chiếu iPhone, kể cả khi gửi từ máy Mac hoặc iPad.").foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
                Link("Thiết lập Bảng nhớ tạm chung", destination:URL(string:"https://support.apple.com/102430")!)
            }
            #if MAS
            Section("Đồng bộ") {
                Toggle("Đồng bộ lịch sử qua iCloud", isOn: Binding(
                    get: { settings.cloudKitSync },
                    set: { on in
                        settings.cloudKitSync = on
                        if on { CloudSyncService.shared.enable() } else { CloudSyncService.shared.stop() }
                    }))
                Text(CloudSyncService.shared.status)
                    .font(.caption).foregroundStyle(.secondary)
            }
            #else
            Section("Đồng bộ") {
                Toggle("Đồng bộ bảng nhớ tạm qua iCloud Drive", isOn: Binding(
                    get: { settings.iCloudSync },
                    set: { _ in AppController.shared.toggleICloudSync() }))
                Text(ClipboardStore.shared.iCloudAvailable
                     ? "Đồng bộ lịch sử và bảng ghim giữa các máy Mac của bạn."
                     : "Đăng nhập iCloud và bật iCloud Drive để đồng bộ.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            #endif


        }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        #if !MAS
        .onAppear { login.refresh() }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)){ _ in login.refresh() }
        #endif
    }

    private var clipColorAccent: Binding<Color> {
        Binding(
            get: { Color(hex: settings.clipColorAccentHex) ?? .pink },
            set: { settings.clipColorAccentHex = NSColor($0).hexString }
        )
    }

    private func modifierPicker(selection: Binding<Int>) -> some View {
        Picker("", selection: selection) {
            ForEach(ShortcutModifier.allCases) { modifier in
                Text("\(modifier.symbol) \(modifier.title)").tag(modifier.carbonValue)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(minWidth: 118)
    }
}

private struct HistoryRetentionSettings: View {
    private var settings = Settings.shared
    @CPState private var draftMode = Settings.shared.historyRetentionMode
    @CPState private var draftLimit = Settings.shared.historyLimit
    @CPState private var draftDays = Settings.shared.historyRetentionDays
    @CPState private var pendingRemovalCount = 0
    @CPState private var confirmingChange = false
    @CPState private var storageBytes: Int64?

    @CPState private var sliderValue = HistoryRetentionPreset(nearestDays: Settings.shared.historyRetentionDays).sliderIndex
    @CPState private var sliderEditing = false

    private var sliderPreset: HistoryRetentionPreset { HistoryRetentionPreset(sliderIndex: sliderValue) }

    private var storageSummary: String {
        let store = ClipboardStore.shared
        let count = store.history.count + store.pinboards.reduce(0) { $0 + $1.items.count }
        let clips = count == 1 ? String(localized: "\(count) mục") : String(localized: "\(count) mục")
        guard let storageBytes else { return clips }
        return "\(clips) · \(ByteCountFormatter.string(fromByteCount: storageBytes, countStyle: .file))"
    }

    private func refreshStorageSize() async {
        let dir = ClipboardStore.shared.dataDirectory
        let includesMedia = dir == ClipboardStore.localBase
        storageBytes = await Task.detached(priority: .utility) {
            Self.directorySize(at: dir) + (includesMedia ? 0 : Self.directorySize(at: FinderMedia.root))
        }.value
    }

    /// Walks the store directory off the main actor; images can make it
    /// large enough that a synchronous walk would hitch the Settings window.
    nonisolated private static func directorySize(at url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(at: url,
                                                              includingPropertiesForKeys: Array(keys)) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            guard let values = try? file.resourceValues(forKeys: keys),
                  values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        return total
    }

    var body: some View {
        Section {
            Picker("Giới hạn lịch sử theo", selection: $draftMode) {
                ForEach(HistoryRetentionMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            if draftMode == .itemCount {
                Stepper(value: $draftLimit, in: 50...ClipboardStore.maximumHistoryCount, step: 50) {
                    LabeledContent("Giữ tối đa", value: String(localized: "\(draftLimit) mục"))
                }
            }
        } header: {
            Text("Lịch sử")
        } footer: {
            // A grouped Form lays Section body rows out on a shared label/control
            // grid that clamps a bare Slider; the footer is plain full-width content.
            if draftMode != .itemCount {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text("Xóa mục cũ hơn")
                        Spacer()
                        Text(sliderPreset.title)
                            .fontWeight(.semibold)
                            .foregroundStyle(Color.accentColor)
                    }
                    Slider(value: $sliderValue,
                           in: 0...Double(HistoryRetentionPreset.allCases.count - 1),
                           step: 1,
                           onEditingChanged: { editing in
                               sliderEditing = editing
                               if !editing { applySliderValue() }
                           })
                    HStack(spacing: 0) {
                        ForEach(HistoryRetentionPreset.allCases) { preset in
                            Text(preset.shortTitle)
                                .font(.system(size: 10, weight: preset == sliderPreset ? .bold : .medium))
                                .foregroundStyle(preset == sliderPreset ? Color.accentColor : .secondary)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            Text(footnote)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, draftMode == .itemCount ? 0 : 4)
            LabeledContent("Dung lượng lịch sử và bảng ghim", value: storageSummary)
        }
        .task {
            await refreshStorageSize()
            for await _ in NotificationCenter.default.notifications(named: .pestyStoreDidSave) {
                await refreshStorageSize()
            }
        }
        .onChange(of: draftMode) { evaluateDraft() }
        .onChange(of: draftLimit) { evaluateDraft() }
        .onChange(of: draftDays) { evaluateDraft() }
        .onChange(of: sliderValue) { if !sliderEditing { applySliderValue() } }
        .alert("Xóa \(pendingRemovalCount) mục?", isPresented: $confirmingChange) {
            Button("Xóa \(pendingRemovalCount) mục", role: .destructive) { commit() }
            Button("Hủy", role: .cancel) { revert() }
        } message: {
            Text("CP sẽ xóa ngay \(pendingRemovalCount) mục khỏi lịch sử trên máy Mac này rồi tự động dọn theo giới hạn mới. Thao tác này không thể hoàn tác. Các mục đã ghim được giữ lại.")
        }
    }

    private var footnote: String {
        if draftMode == .timeInterval {
            return "CP giữ tối đa 50.000 mục gần nhất trong khoảng thời gian đã chọn. Các mục đã ghim được giữ riêng."
        }
        return "Chỉ dọn lịch sử trên máy Mac này. Các mục đã ghim được giữ lại."
    }

    private func evaluateDraft() {
        let count = ClipboardStore.shared.retentionRemovalCount(
            mode: draftMode, limit: draftLimit, days: draftDays)
        if count > 0 {
            pendingRemovalCount = count
            confirmingChange = true
        } else {
            commit()
        }
    }

    private func commit() {
        settings.historyRetentionMode = draftMode
        settings.historyLimit = draftLimit
        settings.historyRetentionDays = draftDays
        ClipboardStore.shared.applyRetentionPolicy()
    }

    private func revert() {
        draftMode = settings.historyRetentionMode
        draftLimit = settings.historyLimit
        draftDays = settings.historyRetentionDays
        sliderValue = HistoryRetentionPreset(nearestDays: draftDays).sliderIndex
    }

    private func applySliderValue() {
        let days = HistoryRetentionPreset(sliderIndex: sliderValue).days
        if days != draftDays { draftDays = days }
    }
}

private struct AboutView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: AppIconProvider.application)
                .resizable().frame(width: 88, height: 88)
            Text("CP").font(.system(size: 26, weight: .bold))
            Text("Phiên bản \(Bundle.main.appVersion)")
                .font(.subheadline).foregroundStyle(.secondary)
            Text("Phát triển từ Pesty 1.4.0 · Giấy phép MIT")
            Text("© 2026 Moamen Basel").foregroundStyle(.secondary)
            Button("Xem giấy phép") {
                if let url=Bundle.main.url(forResource:"LICENSE",withExtension:"txt"){ NSWorkspace.shared.open(url) }
            }
            Button("Thoát CP", role: .destructive) {
                NSApp.terminate(nil)
            }
            .padding(.top, 8)
            Spacer()
            Text("Giấy phép MIT · Xây dựng bằng SwiftUI")
                .font(.caption).foregroundStyle(.tertiary)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
