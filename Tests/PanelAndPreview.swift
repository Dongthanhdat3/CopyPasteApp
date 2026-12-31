import AppKit
import SwiftUI

// Build this entry point instead of Main.swift. Use a disposable user home.
@main struct PanelAndPreview {
    @MainActor static func main() {
        let url = { (s:String) in URL(string:s)! }
        let gate = BrowserSubject.ScreenState()
        precondition(!gate.mayAttempt(preflight:false,requested:false,now:0))
        precondition(gate.mayAttempt(preflight:false,requested:true,now:1))
        gate.denied(now:2)
        precondition(!gate.mayAttempt(preflight:false,requested:true,now:3))
        precondition(gate.mayAttempt(preflight:true,requested:true,now:4))
        precondition(gate.mayAttempt(preflight:false,requested:true,now:15))
        gate.verified()
        precondition(gate.deniedAt == nil)
        let sheet = "https://docs.google.com/spreadsheets/d/Aa_b-42/edit"
        let shared = url(sheet + "?usp=sharing&gid=705")
        let live = "https://docs.google.com/spreadsheets/u/1/d/Aa_b-42/edit#gid=705"
        let doc = "https://docs.google.com/document/d/Ab34"
        let project = "https://www.canva.com/design/ProjectA"
        precondition(BrowserSubject.matches(live,shared))
        precondition(BrowserSubject.matches(live,url(sheet+"?usp=drive_link")))
        precondition(BrowserSubject.matches(doc+"/edit",url("https://drive.google.com/open?id=Ab34")))
        precondition(BrowserSubject.matches(doc+"/edit?tab=t.0",url(doc+"?usp=sharing")))
        for other in [sheet+"#gid=70",sheet+"?gid=705#gid=706",sheet+"d#gid=705",sheet+"?gid=705&range=A3",sheet.replacingOccurrences(of:"Aa",with:"aa")+"#gid=705",doc+"#gid=705","https://example.org/"+sheet] {
            precondition(!BrowserSubject.matches(live,url(other)),other)
        }
        precondition(BrowserSubject.matches(project+"/edit",url(project+"/share12/view")))
        precondition(!BrowserSubject.matches(project+"/X/edit",url(project+"/Y/view")))
        precondition(!BrowserSubject.matches(project+"2/edit",url(project+"/view")))
        precondition(!BrowserSubject.matches(project+"/edit?page=2",url(project+"/view?page=3")))
        let card = CGRect(x:104,y:567,width:196,height:200)
        let cover = CGRect(x:104,y:567,width:196,height:147)
        let peer = CGRect(x:324,y:567,width:196,height:147)
        let safe = CGRect(x:0,y:118,width:1440,height:782)
        precondition(BrowserSubject.coverBounds(card:card,siblings:[peer,cover],safe:safe) == cover.insetBy(dx:2,dy:2))
        precondition(BrowserSubject.coverBounds(card:card,siblings:[cover],safe:CGRect(x:0,y:0,width:1440,height:600)) == nil)
        let form = "https://docs.google.com/forms/d/e/FormAlpha/viewform"
        let second = "https://docs.google.com/forms/d/e/FormBeta/viewform"
        precondition(BrowserSubject.matches(form,url(form+"?usp=sf_link")))
        precondition(!BrowserSubject.matches(second,url(form)))
        precondition(!BrowserSubject.matches(form,url(form+"?entry.123=sample")))
        precondition(!BrowserSubject.matches(form,url("https://docs.google.com/forms/d/FormAlpha/edit")))
        let shortForm = url("https://forms.gle/ExampleTest42")
        precondition(LinkIdentity.address("forms.gle/ExampleTest42") == shortForm)
        precondition(ShortDesign.permitsTarget(url(form),from:shortForm))
        precondition(!ShortDesign.permitsTarget(url(sheet),from:shortForm))
        precondition(!ShortDesign.permitsTarget(url("https://docs.google.com.invalid/forms/d/e/FormAlpha/viewform"),from:shortForm))
        precondition(!ShortDesign.permitsTarget(url(form),from:url("https://canva.link/ShortExample")))
        for address in [form,shortForm.absoluteString,"https://express.adobe.com/id/urn:aaid:sc:XX:Demo",
                        "https://acrobat.adobe.com/id/urn:aaid:sc:XX:A","https://xd.adobe.com/view/Test-12/",
                        "https://indd.adobe.com/view/Example","https://miro.com/app/board/abc123/"] {
            let info = LinkIdentity(address)!
            precondition(BrowserSubject.documentPreview(info) && !info.permitsLoading)
            precondition(!BrowserSubject.matches(address+"2",info.url))
        }
        precondition(!BrowserSubject.isDocument(url("https://express.adobe.com/")))
        precondition(!BrowserSubject.isDocument(url("https://express.adobe.com.example.org/id/abc")))
        precondition(BrowserSubject.documentPreview(LinkIdentity("https://example.org/documents/a19")!))
        let landing = "<head><meta content='\(project)/edit' property='og:url'></head>"
        precondition(ShortDesign.canonical(Data(landing.utf8)) == url(project+"/edit"))
        let conflict = "<link rel='canonical' href='\(project)2/edit'>" + landing
        precondition(ShortDesign.canonical(Data(conflict.utf8)) == nil)
        precondition(ShortDesign.canonical(Data(landing.replacingOccurrences(of:"canva.com",with:"canva.com.example.org").utf8)) == nil)
        precondition(BrowserSubject.documentPreview(LinkIdentity("https://example.org/d/test.docx?token=secret")!))
        precondition(!BrowserSubject.documentPreview(LinkIdentity("https://example.org/account")!))
        precondition(BrowserSubject.isShortDesign(url("https://canva.link/test123?utm_source=copy")))
        precondition(!BrowserSubject.isShortDesign(url("https://canva.link.evil.test/test123")))
        precondition(!BrowserSubject.isShortDesign(url("https://canva.link/test123?token=secret")))
        for s in [live, doc, project+"/edit", "https://canva.link/test123", "https://drive.google.com/file/d/test/view","https://tenant.sharepoint.com/:x:/r/document","https://www.dropbox.com/scl/fi/test/demo.xlsx"] {
            precondition(!LinkIdentity(s)!.permitsLoading)
        }
        precondition(LinkIdentity("https://example.org/files/123")!.downloadRoute)
        precondition(!LinkIdentity("https://example.org/files/123?token=foo")!.downloadRoute)
        precondition(!LinkIdentity("https://docs.google.com/document/d/id/export")!.downloadRoute)
        precondition(DocumentThumbnail.fileType("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet") == "xlsx")
        precondition(DocumentThumbnail.fileType("text/html") == nil)
        let size = CGSize(width:1280,height:800)
        let canvas = CGContext(data:nil,width:1280,height:800,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
        canvas.setFillColor(gray:1,alpha:1)
        canvas.fill(CGRect(origin:.zero,size:size))
        let pixels = canvas.makeImage()!
        let dir = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:dir) }
        for s in [live,doc,project+"/edit"] {
            let crop = BrowserSubject.documentRect(size,url:url(s))!
            let thumb = BrowserSubject.thumbnail(pixels,size:size,crop:crop)!
            let id = DocumentArtwork.write(thumb,for:url(s),in:dir)!
            precondition(DocumentArtwork.read(id,for:url(s),in:dir)?.width == thumb.width)
            precondition(DocumentArtwork.read(id,for:url(s+"2"),in:dir) == nil)
            precondition(BrowserSubject.thumbnail(pixels,size:size,crop:CGRect(x:0,y:0,width:100,height:100)) == nil)
        }
        let screen = CGRect(x:-1234,y:27,width:1234,height:788)
        for edge in PanelEdge.allCases {
            let f = edge.frame(height:370,cardWidth:250,in:screen)
            precondition(screen.contains(f))
            precondition(edge.vertical ? f.height == screen.height && f.width == 282 : f.width == screen.width && f.height == 370)
            precondition(edge == .top || edge == .right ? f.maxX == screen.maxX && f.maxY == screen.maxY : f.minX == screen.minX && f.minY == screen.minY)
            precondition(edge.hidden(f) != f)
        }
        print("PASS identity, privacy, crop, cache and edge geometry")
        guard CommandLine.arguments.contains("--render") else { return }
        _ = NSApplication.shared
        let path = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"]!
        precondition(ClipboardStore.localBase.path.hasPrefix(path+"/") && !Settings.shared.iCloudSync)
        let store = ClipboardStore.shared
        precondition(store.history.isEmpty)
        store.addCaptured(ClipItem(type: .table, text: "A\tB\n1\t2"))
        store.addCaptured(ClipItem(type: .file, fileURLs: ["file:///tmp/stash-test-missing.txt"]))
        store.addCaptured(ClipItem(type: .richText, text: String(repeating: "Sixtwo Stash. ", count: 50)))
        for i in (1...3).reversed() { store.addCaptured(ClipItem(type:.text,text:"Clip \(i)")) }
        precondition(store.stripItems.first?.text == "Clip 1")
        let settings = Settings.shared
        precondition(BarResizeGeometry.defaultHeight == 360 && BarResizeGeometry.defaultWidth == 228)
        precondition(BarResizeGeometry.legacyWidth(height: 360, offset: 0) == 228)
        settings.cardWidth = 228
        precondition(BarResizeGeometry.legacyWidth(height: 330, offset: 56) == 260)
        precondition(BarResizeGeometry.legacyWidth(height: 330, offset: -80) == 180)
        settings.barHeight = 340
        Settings.shared.liquidGlass = true
        for edge in PanelEdge.allCases {
            Settings.shared.panelEdge = edge
            let controller = BarWindowController()
            controller.show(immediate:true)
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.42))
            let panel = controller.window!
            let view = panel.contentView!
            precondition(panel.frame == edge.frame(height:340,cardWidth:Settings.shared.cardWidth,in:panel.screen!.visibleFrame))
            let screen = panel.screen!.visibleFrame
            func pump() { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.12)) }
            func snapshot(_ suffix: String) {
                let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: rep)
                try! rep.representation(using: .png, properties: [:])!
                    .write(to: URL(fileURLWithPath: edge.rawValue + suffix + ".png"))
            }
            func drag(_ delta: CGFloat, cancel: Bool = false) {
                let original = panel.frame
                var start = CGPoint(x: original.midX, y: original.midY)
                var movement = CGPoint.zero
                switch edge {
                case .top: start.y = original.minY + 4; movement.y = -delta
                case .bottom: start.y = original.maxY - 4; movement.y = delta
                case .left: start.x = original.maxX - 4; movement.x = delta
                case .right: start.x = original.minX + 4; movement.x = -delta
                }
                func send(_ type: NSEvent.EventType, _ point: CGPoint) {
                    let event = NSEvent.mouseEvent(with: type, location: panel.convertPoint(fromScreen: point),
                        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
                    panel.sendEvent(event)
                }
                let end = CGPoint(x: start.x + movement.x, y: start.y + movement.y)
                send(.leftMouseDown, start)
                precondition(panel.firstResponder is BarResizeHandleResponder, "handle missed on \(edge)")
                send(.leftMouseDragged, end)
                pump()
                let expected = edge.frame(height: settings.barHeight + delta, cardWidth: settings.cardWidth + delta, in: screen)
                precondition(panel.frame == expected && view.frame.size == expected.size, "drag \(edge) \(panel.frame) expected \(expected)")
                if cancel { panel.firstResponder?.cancelOperation(nil) }
                send(.leftMouseUp, end)
                pump()
                precondition(panel.frame == (cancel ? original : expected))
                precondition(!(panel.firstResponder is BarResizeHandleResponder))
                precondition(panel.frame == edge.frame(height: settings.barHeight, cardWidth: settings.cardWidth, in: screen))
            }
            snapshot("")
            drag(900, cancel: true)
            drag(58, cancel: true)
            drag(35)
            precondition(settings.barHeight == (edge.vertical ? 340 : 375))
            precondition(settings.cardWidth == (edge.vertical ? 263 : 228))
            drag(-550)
            precondition(edge.vertical ? settings.cardWidth == 100 : settings.barHeight == 200)
            settings.cardWidth = 100
            settings.barHeight = 200
            pump()
            precondition(panel.frame == edge.frame(height: 200, cardWidth: 100, in: screen))
            snapshot("-min")
            if edge == .right {
                store.pickingApps = true
                pump()
                snapshot("-picker")
                store.pickingApps = false
                store.barInputMode = .search
                store.searchText = "Clip"
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.36))
                snapshot("-search")
                store.searchText = ""
                store.barInputMode = .cards
                pump()
            }
            drag(38)
            controller.hide(immediate: true)
            controller.show(immediate: true)
            pump()
            precondition(panel.frame == edge.frame(height: 238, cardWidth: 138, in: screen))
            settings.barHeight = 330
            settings.cardWidth = 180
            pump()
            precondition(panel.frame == edge.frame(height: 330, cardWidth: 180, in: screen))
            snapshot("-180")
            controller.hide(immediate:true)
            settings.barHeight = 340
            settings.cardWidth = 228
            print(edge, panel.frame)
        }
    }
}
