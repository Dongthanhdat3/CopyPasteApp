import SwiftUI
import AppKit

@MainActor enum SourceDirectory {
    static let phone = "com.apple.ScreenContinuity"
    static var names = [String:String]()
    static func name(_ id:String) -> String {
        if id == phone {return "Phản chiếu iPhone"}
        if let name = names[id] { return name }
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:id)
        let title = url.map { FileManager.default.displayName(atPath:$0.path) } ?? id
        let label = title.hasSuffix(".app") ? String(title.dropLast(4)) : title
        names[id] = label
        return label
    }
    static func all(_ store:ClipboardStore)->[String] {
        var found = Set(store.filterApps + [phone])
        for clip in store.history + store.pinboards.flatMap({$0.items}) {
            if let id = clip.sourceBundleID { found.insert(id); if let n = clip.sourceAppName {names[id]=n} }
        }
        for url in NSWorkspace.shared.runningApplications.compactMap({$0.activationPolicy == .regular ? $0.bundleURL:nil}) {
            if let id=Bundle(url:url)?.bundleIdentifier { found.insert(id) }
        }
        let recent = found
        for folder in ["/Applications","/System/Applications","/System/Applications/Utilities",NSHomeDirectory()+"/Applications"] {
            let urls = try? FileManager.default.contentsOfDirectory(at:URL(fileURLWithPath:folder),includingPropertiesForKeys:nil,options:[.skipsHiddenFiles])
            for url in urls ?? [] where url.pathExtension == "app" {
                if let id = Bundle(url:url)?.bundleIdentifier {
                    found.insert(id)
                    if names[id] == nil {names[id]=url.deletingPathExtension().lastPathComponent}
                }
            }
        }
        found.remove(Bundle.main.bundleIdentifier ?? "")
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
        }.buttonStyle(.plain).help("Lọc theo ứng dụng").accessibilityLabel("Lọc theo ứng dụng")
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
            HStack {
                Image(systemName:"magnifyingglass")
                TextField("Tìm ứng dụng",text:$query).textFieldStyle(.plain).focused($focused)
                    .onSubmit { if !picks.isEmpty {apply()} else if let first=results.first {picks.insert(first)} }
                Button("Hủy"){store.pickingApps = false}.buttonStyle(.plain).foregroundStyle(Color.primary)
                Button(picks.isEmpty ? "Thêm bộ lọc":"Thêm \(picks.count) ứng dụng"){apply()}.buttonStyle(.borderedProminent).disabled(picks.isEmpty)
            }
            Divider()
            ScrollView {
                LazyVGrid(columns:[GridItem(.adaptive(minimum:190), spacing:8)],spacing:6){
                    ForEach(results,id:\.self) {id in
                        let on = picks.contains(id)
                        Button {
                            if on {picks.remove(id)} else {picks.insert(id)}
                        } label:{
                            HStack(spacing:6) {
                                Image(nsImage:AppIconProvider.icon(forBundleID:id)).resizable().frame(width:32,height:32)
                                Text(SourceDirectory.name(id)).lineLimit(1)
                                Spacer(minLength:0)
                                Image(systemName:on ? "checkmark.circle.fill":"circle").opacity(on ? 1:0.4)
                            }.padding(.horizontal,8).frame(height:43)
                                .foregroundStyle(on ? Color.white:Color.primary)
                                .background(on ? Theme.selection:Color.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:12))
                        }.buttonStyle(.plain).help(id)
                    }
                }
                if results.isEmpty {Text("Không tìm thấy ứng dụng").foregroundStyle(.secondary).padding()}
            }
        }.padding(14).background(.regularMaterial,in:RoundedRectangle(cornerRadius:20))
            .padding(.horizontal,22).padding(.vertical,12)
            .onAppear { apps=SourceDirectory.all(store);focused=true }
    }
}
