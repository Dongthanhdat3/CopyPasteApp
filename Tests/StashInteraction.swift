import AppKit
import Carbon.HIToolbox

// Compile in place of Main.swift. Use CFFIXED_USER_HOME pointing to a fresh temporary home.
@main struct StashInteraction {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"]!
        precondition(ClipboardStore.localBase.path.hasPrefix(home + "/") && !Settings.shared.iCloudSync)
        let store = ClipboardStore.shared
        precondition(store.history.isEmpty)
        let missing = "test.deleted." + UUID().uuidString
        store.addCaptured(ClipItem(type:.text,text:"Past",sourceBundleID:missing,sourceAppName:"Uninstalled"))
        store.pinnedApps = [missing]
        store.activeApps = [missing]
        let apps = SourceDirectory.all(store)
        precondition(!apps.contains(missing) && apps.contains("com.apple.finder"))
        precondition(!store.filterApps.contains(missing) && store.activeApps.isEmpty)
        precondition(store.pinnedApps == [missing] && store.history.first?.sourceBundleID == missing)
        print("PASS installed apps, hidden orphan pin, unchanged history")
        let png = try Data(contentsOf:URL(fileURLWithPath:CommandLine.arguments[1]))
        let source = store.captureDirectory.appendingPathComponent("Test.png")
        try png.write(to:source)
        let (item, copy) = try ImageCardDrag.payload(source)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        precondition(board.writeObjects([item]))
        let files = board.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL]
        precondition(files == [copy] && copy != source && copy.pathExtension == "png")
        let received = try Data(contentsOf:copy)
        precondition(png == received && board.data(forType:.png) == png && NSImage(pasteboard:board) != nil)
        try FileManager.default.removeItem(at:copy)
        precondition(FileManager.default.fileExists(atPath:source.path))
        print("PASS image and file consumers, byte-identical, history file preserved")
        store.addCaptured(ClipItem(type:.image,imageFileName:"Test.png"))
        let controller = BarWindowController()
        let key = SessionKey(0x53525453)
        key.start(SessionKey.Combo(kVK_ANSI_B,cmdKey | controlKey | shiftKey | optionKey))
        defer { key.reset() }
        precondition(!key.unavailable)
        var count=0
        key.onTrigger = {
            count += 1
            if controller.isPresented { controller.hide(immediate:true) }
            else { store.prepareForBarPresentation(); controller.show(immediate:true) }
        }
        for index in 1...10 {
            key.receive(press:true)
            key.receive(press:false)
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.1))
            precondition(count==index && controller.isPresented == (index%2==1))
            precondition(controller.window?.isVisible == controller.isPresented)
        }
        print("PASS 10 panel toggles via shortcut handler with image history")
    }
}
