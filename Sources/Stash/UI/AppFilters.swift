import SwiftUI
import AppKit

@MainActor enum SourceDirectory {
    static let phone = "com.apple.ScreenContinuity"
    private static var names = [String:String]()
    private static let roots = ["/Applications", "/System/Applications",
        "/System/Applications/Utilities", NSHomeDirectory()+"/Applications"]
    static func valid(_ url: URL, id: String) -> Bool {
        let path = url.standardizedFileURL.resolvingSymlinksInPath()
        guard path.pathExtension.lowercased() == "app",
              !path.pathComponents.contains(where: { [".Trash", ".Trashes", "AppTranslocation"].contains($0) }),
              FileManager.default.fileExists(atPath: path.path),
              let app = Bundle(url:path), app.bundleIdentifier == id,
              let binary = app.executableURL else { return false }
        return FileManager.default.isExecutableFile(atPath:binary.path)
    }
    // The original WMOS and CP may still be installed under the same bundle IDs.
    static func sixtwo(_ id: String) -> URL? {
        let name: String
        switch id {
        case "vn.wmos.launcher": name = "Sixtwo Launch"
        case "vn.cp.clipboard": name = "Sixtwo Stash"
        default: return nil
        }
        let url = URL(fileURLWithPath: "/Applications/" + name + ".app")
        return valid(url, id: id) ? url : nil
    }
    static func installed(_ id: String) -> URL? {
        if let current = sixtwo(id) { return current }
        let live = NSRunningApplication.runningApplications(withBundleIdentifier:id)
            .filter { !$0.isTerminated && $0.activationPolicy == .regular }.compactMap(\.bundleURL)
        let candidates = live + NSWorkspace.shared.urlsForApplications(withBundleIdentifier:id)
            .filter { url in roots.contains { url.path.hasPrefix($0 + "/") } || url.path.hasPrefix("/System/") }
        return candidates.first { valid($0, id:id) }
    }
    private static func title(_ url: URL) -> String {
        let title = FileManager.default.displayName(atPath:url.path)
        return title.hasSuffix(".app") ? String(title.dropLast(4)) : title
    }
    static func name(_ id:String) -> String {
        if id == phone {return "Phản chiếu iPhone"}
        if let name = names[id] { return name }
        return installed(id).map(title) ?? id
    }
    static func all(_ store:ClipboardStore)->[String] {
        // History is a ranking signal only. Never resurrect a removed bundle from a clip.
        let recent = Set(store.filterApps + [phone] + store.history.compactMap(\.sourceBundleID)
            + store.pinboards.flatMap { $0.items.compactMap(\.sourceBundleID) })
        var apps = [String:URL]()
        func collect(_ url:URL) {
            guard let id = Bundle(url:url)?.bundleIdentifier, apps[id] == nil, valid(url,id:id) else {return}
            apps[id] = sixtwo(id) ?? url
        }
        for app in NSWorkspace.shared.runningApplications where !app.isTerminated && app.activationPolicy == .regular {
            if let url = app.bundleURL { collect(url) }
        }
        for folder in roots {
            let urls = try? FileManager.default.contentsOfDirectory(at:URL(fileURLWithPath:folder),includingPropertiesForKeys:nil,options:[.skipsHiddenFiles])
            for url in urls ?? [] where url.pathExtension == "app" { collect(url) }
        }
        for id in recent where apps[id] == nil && id != phone { apps[id] = installed(id) }
        names = apps.mapValues(title)
        AppIconProvider.refresh(apps)
        var found = Set(apps.keys)
        found.insert(phone)
        found.remove(Bundle.main.bundleIdentifier ?? "")
        store.refreshFilterApps(found)
        return found.sorted { a,b in
            if recent.contains(a) != recent.contains(b) { return recent.contains(a) }
            return name(a).localizedStandardCompare(name(b)) == .orderedAscending
        }
    }
}

struct AppFilters: View {
    @Bindable private var store = ClipboardStore.shared
    var body: some View {
        Button {
            AppController.shared.focusCards()
            store.pickingApps.toggle()
        } label:{
            Image(systemName:store.pickingApps ? "xmark.circle.fill":"plus.circle.fill")
                .font(.system(size:22,weight:.semibold)).symbolRenderingMode(.palette).foregroundStyle(Color.white,Theme.selection)
                .frame(width:30,height:26).contentShape(Rectangle())
        }.buttonStyle(.plain)
        .task(id:store.barPresentationToken) {
            let ids = Set(store.pinnedApps + store.sessionApps)
            guard !ids.isEmpty else {return}
            store.refreshFilterApps(Set(ids.filter { $0 == SourceDirectory.phone || SourceDirectory.installed($0) != nil }))
        }.help("Lọc theo ứng dụng").accessibilityLabel("Lọc theo ứng dụng")
        ForEach(store.filterApps,id:\.self) { id in
            let active = store.activeApps.contains(id)
            let pinned = store.pinnedApps.contains(id)
            Button {
                store.pickingApps = false
                AppController.shared.focusCards()
                store.toggleApp(id)
            } label:{
                HStack(spacing:4){
                    Image(nsImage: AppIconProvider.icon(forBundleID:id)).resizable().frame(width:21,height:21)
                    Text(SourceDirectory.name(id)).font(.system(size:12,weight:.medium)).lineLimit(1)
                    if pinned {Image(systemName:"pin.fill").font(.system(size:9))}
                }.padding(.leading,5).padding(.trailing,10).frame(height:26)
                    .foregroundStyle(Theme.chromeTextPrimary)
                    .background(active ? Theme.pillSelected : Theme.pillBG,in:Capsule())
                    .modifier(FilterLens())
                    .overlay { Capsule().strokeBorder(active ? Theme.selection : .clear,lineWidth:1.5) }
                    .opacity(active ? 1:0.57)
            }.buttonStyle(.plain).fixedSize()
                .contextMenu {
                    Button(pinned ? "Bỏ ghim" : "Ghim", systemImage:pinned ? "pin.slash":"pin"){store.togglePin(id)}
                    Button("Gỡ bộ lọc",systemImage:"minus.circle",role:.destructive){store.removeApp(id)}
                }
        }
    }
}

struct AppPicker: View {
    let compact: Bool
    @Bindable private var store = ClipboardStore.shared
    @CPState private var apps:[String] = []
    @CPState private var picks = Set<String>()
    @CPState private var query = ""
    @FocusState private var focused:Bool
    var results:[String] {apps.filter{query.isEmpty || SourceDirectory.name($0).localizedStandardContains(query) || $0.localizedCaseInsensitiveContains(query)}}
    func apply(){
        store.applyApps(apps.filter{picks.contains($0)})
        AppController.shared.focusCards()
    }
    var body:some View {
        VStack(spacing:10){
            let layout = compact ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout())
            layout {
                HStack {
                    Image(systemName:"magnifyingglass")
                    TextField(compact ? "Tìm" : "Tìm ứng dụng",text:$query).textFieldStyle(.plain).focused($focused)
                        .onSubmit { if !picks.isEmpty {apply()} else if let first=results.first {picks.insert(first)} }
                }
                HStack {
                    Button("Hủy"){store.pickingApps = false}.buttonStyle(.plain).foregroundStyle(Color.primary)
                    Button(compact ? "Thêm" : (picks.isEmpty ? "Thêm bộ lọc":"Thêm \(picks.count) ứng dụng")){apply()}
                        .buttonStyle(.borderedProminent).disabled(picks.isEmpty)
                }
            }
            Divider()
            ScrollView {
                LazyVGrid(columns:[GridItem(compact ? .flexible(minimum: 0) : .adaptive(minimum:190), spacing:8)],spacing:6){
                    ForEach(results,id:\.self) {id in
                        let on = picks.contains(id)
                        Button {
                            if on {picks.remove(id)} else {picks.insert(id)}
                        } label:{
                            HStack(spacing:6) {
                                Image(nsImage:AppIconProvider.icon(forBundleID:id)).resizable().frame(width:compact ? 20 : 32,height:compact ? 20 : 32)
                                Text(SourceDirectory.name(id)).lineLimit(1)
                                Spacer(minLength:0)
                                Image(systemName:on ? "checkmark.circle.fill":"circle").opacity(on ? 1:0.4)
                            }.padding(.horizontal,compact ? 3 : 8).frame(height:43)
                                .foregroundStyle(on ? Color.white:Color.primary)
                                .background(on ? Theme.selection:Color.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:12))
                        }.buttonStyle(.plain).help(id)
                    }
                }
                if results.isEmpty {Text("Không tìm thấy ứng dụng").foregroundStyle(.secondary).padding()}
            }
        }.padding(compact ? 5 : 14).background(.regularMaterial,in:RoundedRectangle(cornerRadius:20))
            .padding(.horizontal,compact ? 12 : 22).padding(.vertical,12)
            .onAppear { apps=SourceDirectory.all(store);focused=true }
    }
}
