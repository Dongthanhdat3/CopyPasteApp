import AppKit
import SwiftUI

final class BarPanel: NSPanel {
    var yieldToEditor = false
    override var canBecomeKey: Bool { !yieldToEditor }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        CardTracking.shared.route(event, in: self) { super.sendEvent($0) }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if AppController.shared.handleBarCommandShortcut(event) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

@MainActor
final class BarWindowController: NSWindowController, NSWindowDelegate {

    /// Where the bar is in its show/hide cycle.
    ///
    /// This is the authoritative answer to "is the bar up?". `NSWindow.isVisible` used
    /// to serve that role, but it only returns to false inside an animation completion
    /// handler, and AppKit drops those handlers when a later animation supersedes them
    /// on the same property. One missed `orderOut` left the panel permanently
    /// "visible", so every hotkey press routed to `hide()` and the bar never came back
    /// until the app was relaunched. That is issue #64.
    private enum Phase: Equatable {
        case hidden
        case showing(Int)
        case shown
        case hiding(Int)
    }

    private var phase: Phase = .hidden
    private var epoch = 0
    private let searchBridge = BarSearchFieldBridge()
    private var targetVisibleFrame: NSRect?
    private var edge: PanelEdge = .bottom
    private var resizeSession: BarResizeSession?

    /// True while the bar is up or on its way up. `AppController.toggleBar` asks this
    /// instead of `window.isVisible`.
    var isPresented: Bool {
        switch phase {
        case .showing, .shown: return true
        case .hidden, .hiding: return false
        }
    }

    private static let showDuration: TimeInterval = 0.22
    private static let hideDuration: TimeInterval = 0.16

    private static var contentBottomExtension: CGFloat {
        if #available(macOS 26.0, *) { return Theme.cornerRadius }
        return 0
    }

    init(moveToActiveSpace: Bool = false) {
        let panel = BarPanel(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 360),
            // Non-activating, so the panel can take key focus even when macOS
            // refuses to activate CP. That happens while another app holds
            // Secure Event Input (Chrome does for a focused password field):
            // the panel never became key, and the post-show check hid it.
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [moveToActiveSpace ? .moveToActiveSpace : .canJoinAllSpaces,
                                    .canJoinAllApplications, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isMovable = false
        // Without this a stray close() would deallocate the panel and leave `window`
        // nil, which is another way to never show the bar again.
        panel.isReleasedWhenClosed = false
        let content = NSHostingView(rootView: BarView(searchBridge: searchBridge))
        if #available(macOS 26.0, *) {
            let glassContent = NSView()
            content.translatesAutoresizingMaskIntoConstraints = false
            glassContent.addSubview(content)
            NSLayoutConstraint.activate([
                content.leadingAnchor.constraint(equalTo: glassContent.leadingAnchor),
                content.trailingAnchor.constraint(equalTo: glassContent.trailingAnchor),
                content.topAnchor.constraint(equalTo: glassContent.topAnchor),
                content.bottomAnchor.constraint(equalTo: glassContent.bottomAnchor,
                                                constant: -Theme.cornerRadius),
            ])

            // The backdrop is separate from the interactive strip, so the
            // transparency slider cannot dim the cards or interfere with focus.
            panel.contentView = glassContent
            panel.hasShadow = false
        } else {
            panel.contentView = content
        }
        super.init(window: panel)
        panel.delegate = self
        NSWorkspace.shared.notificationCenter.addObserver(self, selector:#selector(spaceChanged),
            name:NSWorkspace.activeSpaceDidChangeNotification, object:nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) unavailable") }

    /// The screen the bar should slide up from: the one under the pointer.
    ///
    /// `NSRect.contains` excludes a rect's max edges, so a pointer sitting exactly on
    /// the boundary between two displays matches none of them. Displays of differing
    /// sizes also leave unreachable gaps in the global coordinate space. Both cases
    /// used to fall through to `NSScreen.main`, which is the screen holding the *key
    /// window* — not the one the pointer is on — so the bar surfaced on the wrong
    /// display. Hit-test with `NSMouseInRect`, then fall back to the nearest screen.
    private static func targetScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        if let hit = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) {
            return hit
        }
        return NSScreen.screens.min { a, b in
            distanceSquared(from: a.frame, to: mouse) < distanceSquared(from: b.frame, to: mouse)
        }
    }

    private static func distanceSquared(from rect: NSRect, to point: NSPoint) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return dx * dx + dy * dy
    }

    /// Bumps the transition counter so any completion still in flight becomes stale.
    private func beginTransition() -> Int {
        epoch &+= 1
        return epoch
    }

    /// Runs `body` exactly once for the transition identified by `token`, and never for
    /// a transition that has already been superseded.
    ///
    /// Both the animation completion handler and a backstop timer call through here.
    /// The timer is what actually guarantees progress - AppKit drops completion handlers
    /// when a later animation replaces them, and relying on one to run was the original
    /// bug. Bumping `epoch` on settle makes the second caller for the same token a no-op.
    private func settle(_ token: Int, _ body: () -> Void) {
        guard epoch == token else { return }
        epoch &+= 1
        body()
    }

    // macOS may acknowledge an order request before the full-screen Space
    // has joined the panel. Retry only this opening, never an older one.
    private var openRequest = 0
    private var openingTime: TimeInterval = 0
    private var openingApp: pid_t?
    private var reordering = false
    private var rebuild: ((BarWindowController) -> Void)?
    private var firstMissingTime: TimeInterval?

    private var mayRepair: Bool {
        guard phase == .shown, let panel = window, !panel.ignoresMouseEvents,
              !AppController.shared.suppressAutoHide, !AppController.shared.nativePaste.active,
              panel.attachedSheet == nil, !NSApp.isHidden else { return false }
        let elapsed = ProcessInfo.processInfo.systemUptime - openingTime
        guard elapsed >= 0, elapsed < 1.35 else { return false }
        // Dock and the outgoing app can briefly own focus during a Space switch.
        // Never take focus back from a deliberate switch away from a visible bar.
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if front != openingApp && (elapsed > 0.65 || (isOnScreen && panel.occlusionState.contains(.visible))) {
            return false
        }
        for event: CGEventType in [.leftMouseDown, .rightMouseDown, .otherMouseDown] {
            if CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType:event) < elapsed {
                return false
            }
        }
        return true
    }

    @objc private func spaceChanged() {
        let request = openRequest
        DispatchQueue.main.asyncAfter(deadline:.now()+0.08) { [weak self] in
            self?.repairIfNeeded(request)
        }
    }

    private func repairIfNeeded(_ request:Int) {
        guard request == openRequest, mayRepair, resizeSession == nil, let panel = window else { return }
        let absent = !isOnScreen || !panel.occlusionState.contains(.visible)
        let needsKey = !panel.isKeyWindow && panel.canBecomeKey &&
            (NSApp.keyWindow == nil || NSApp.keyWindow === panel)
        let now = ProcessInfo.processInfo.systemUptime
        if !absent && !needsKey { firstMissingTime = nil }
        guard absent || needsKey || !hasCurrentGeometry else { return }
        // Occlusion is updated asynchronously. Removing a freshly ordered
        // panel before the first frame commits restarts that wait forever.
        if absent || needsKey {
            if let firstMissingTime, now - firstMissingTime >= 0.18, let rebuild {
                self.rebuild = nil
                rebuild(self)
                return
            }
            if firstMissingTime == nil {
                firstMissingTime = now
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.21) { [weak self] in
                    self?.repairIfNeeded(request)
                }
            }
        }
        reordering = true
        defer { reordering = false }
        if absent && !panel.isOnActiveSpace { panel.orderOut(nil) }
        if (absent || !hasCurrentGeometry), let screen = Self.targetScreen() {
            targetVisibleFrame = screen.visibleFrame
            let frame = edge.frame(height:Settings.shared.barHeight,cardWidth:Settings.shared.cardWidth,in:screen.visibleFrame)
            panel.setFrame(frame,display:false)
            panel.contentView?.frame = BarResizeGeometry.presentedContentFrame(
                panelSize:frame.size,bottomExtension:Self.contentBottomExtension)
        }
        if absent {
            panel.contentView?.layer?.removeAllAnimations()
            panel.contentView?.isHidden = false
            panel.contentView?.alphaValue = 1
            panel.alphaValue = 1
        }
        panel.orderFrontRegardless()
        if !panel.isKeyWindow { panel.makeKey() }
    }

    var hasCurrentGeometry: Bool {
        NSScreen.screens.contains { $0.visibleFrame == targetVisibleFrame }
    }
    var shouldDismissForShortcut: Bool {
        guard isOnScreen, hasCurrentGeometry, Self.targetScreen()?.visibleFrame == targetVisibleFrame, let panel = window else { return false }
        // Occlusion updates can trail an animation by a run-loop turn.
        if case .showing = phase { return true }
        return panel.occlusionState.contains(.visible) &&
            (panel.isKeyWindow || AppController.shared.nativePaste.active || !Settings.shared.hideOnClickOutside)
    }
    var isOnScreen:Bool {
        guard isPresented, !NSApp.isHidden, let panel=window, panel.isVisible, panel.isOnActiveSpace,
              !panel.ignoresMouseEvents,
              !panel.isMiniaturized, panel.alphaValue > 0.01,
              NSScreen.screens.contains(where: { $0.frame.intersects(panel.frame) }),
              let content=panel.contentView else {return false}
        if case .showing = phase {return true}
        let visible = content.frame.intersection(NSRect(origin: .zero, size: panel.frame.size))
        return visible.width >= panel.frame.width * 0.9 && visible.height >= panel.frame.height * 0.9
            && !content.isHidden && content.alphaValue > 0.01
    }

    func show(immediate:Bool=false, rebuild: ((BarWindowController) -> Void)? = nil) {
        guard let panel = window else { return }
        guard let screen = Self.targetScreen() else { return }
        panel.level = .statusBar
        self.rebuild = rebuild
        openRequest &+= 1
        openingApp = NSWorkspace.shared.frontmostApplication?.processIdentifier
        firstMissingTime = nil
        let request = openRequest
        let vf = screen.visibleFrame
        edge = Settings.shared.panelEdge
        let onScreen = edge.frame(height: Settings.shared.barHeight, cardWidth: Settings.shared.cardWidth, in: vf)
        // Retarget a live dismissal instead of jumping to the start frame.
        // AppKit continues a view animator from its displayed position.
        let reversing = !immediate && panel.isVisible && panel.frame == onScreen
            && phase != .hidden && panel.contentView?.isHidden == false
        targetVisibleFrame = vf
        resizeSession = nil

        // The panel stays parked at its final frame and the content slides up *inside*
        // it. Animating the window frame itself is not safe on multi-display setups:
        // the old staging rect (vf.minY - height) is only genuinely off-screen when
        // nothing sits below the target display. With displays stacked vertically it
        // lands on the neighbouring screen, so the bar appeared there in full and then
        // flew across the bezel. A view clipped to the window can never escape it.
        if panel.frame != onScreen { panel.setFrame(onScreen, display: false) }
        guard let content = panel.contentView else { return }
        let bottomExtension = Self.contentBottomExtension
        let resting = BarResizeGeometry.presentedContentFrame(
            panelSize: onScreen.size, bottomExtension: bottomExtension)
        content.autoresizingMask = []
        let token = beginTransition()
        let direct = immediate || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        phase = .showing(token)
        PreviewGate.shared.open=true
        content.isHidden = false
        if direct || !reversing {
            content.layer?.removeAllAnimations()
            content.frame = direct ? resting : edge.hidden(resting)
            content.alphaValue = direct ? 1 : 0
        }
        (panel as? BarPanel)?.yieldToEditor = false
        panel.ignoresMouseEvents = false
        panel.alphaValue = 1
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        if panel.isMiniaturized {panel.deminiaturize(nil)}

        panel.orderFrontRegardless()
        panel.makeKeyAndOrderFront(nil)
        openingTime = ProcessInfo.processInfo.systemUptime
        for delay in [0.10, 0.35, 0.65, 1.12] {
            DispatchQueue.main.asyncAfter(deadline:.now()+delay) { [weak self] in
                self?.repairIfNeeded(request)
            }
        }
        // The first time a panel becomes key, AppKit hands first responder to
        // its only key view: the search field. The bar always opens on the
        // cards, so take it back; left there, Command-C, Command-arrow and
        // Shift-arrow edit an empty query instead of acting on the strip.
        searchBridge.resign()

        // The panel keeps its first responder across orderOut, so a resize
        // drag that ended without returning focus would hand every key of the
        // next presentation to the handle. Opening the bar always starts from
        // the strip.
        if panel.firstResponder is BarResizeHandleResponder {
            panel.makeFirstResponder(nil)
        }

        if direct {
            phase = .shown
            if !panel.isKeyWindow {panel.makeKeyAndOrderFront(nil)}
            return
        }
        let finish: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            self.settle(token) {
                // Also repair a transition interrupted by a display change.
                content.frame = resting
                content.alphaValue = 1
                self.phase = .shown
                // During Space changes the window server may not grant key focus
                // on the first orderFront. Respect an intentional outside click.
                if panel.isVisible, !panel.isKeyWindow, !AppController.shared.nativePaste.active,
                   !AppController.shared.suppressAutoHide {
                    if Settings.shared.hideOnClickOutside && NSEvent.pressedMouseButtons != 0 &&
                       !panel.frame.contains(NSEvent.mouseLocation) {
                        AppController.shared.hideBar()
                    } else {
                        panel.makeKeyAndOrderFront(nil)
                    }
                }
            }
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = Self.showDuration
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.18, 0.88, 0.32, 1)
            content.animator().frame = resting
            content.animator().alphaValue = 1
        }, completionHandler: { DispatchQueue.main.async(execute: finish) })
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.showDuration + 0.05, execute: finish)
    }

    func hide(immediate:Bool = false) {
        guard let panel = window, let content = panel.contentView else { return }
        guard isPresented else { return }
        openRequest &+= 1
        CardTracking.shared.reset()
        cancelBarResize()

        let token = beginTransition()
        phase = .hiding(token)
        PreviewGate.shared.open=false
        panel.ignoresMouseEvents = true
        if immediate || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            content.layer?.removeAllAnimations()
            panel.orderOut(nil)
            phase = .hidden
            return
        }
        let down = edge.hidden(BarResizeGeometry.presentedContentFrame(
            panelSize: panel.frame.size, bottomExtension: Self.contentBottomExtension
        ))

        let finish: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            self.settle(token) {
                panel.orderOut(nil)
                self.phase = .hidden
            }
        }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = Self.hideDuration
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0, 0.6, 1)
            content.animator().frame = down
            content.animator().alphaValue = 0
        }, completionHandler: { DispatchQueue.main.async(execute: finish) })
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.hideDuration + 0.05, execute: finish)
    }

    /// Drops the bar with no animation and no completion handler to depend on.
    /// Used after sleep or a display change, where an in-flight transition can be
    /// left stranded on a screen that no longer exists.
    func forceHide() {
        openRequest &+= 1
        CardTracking.shared.reset()
        PreviewGate.shared.open=false
        resizeSession = nil
        _ = beginTransition()
        phase = .hidden
        window?.contentView?.layer?.removeAllAnimations()
        window?.orderOut(nil)
    }

    var searchOwnsFirstResponder: Bool {
        searchBridge.ownsFirstResponder(in: window)
    }

    @discardableResult
    func focusSearchAtEnd() -> Bool {
        searchBridge.focusAtEnd()
    }

    func resignSearch() {
        searchBridge.resign()
    }

    func beginBarResize(at screenPoint: NSPoint) {
        guard phase == .shown,
              resizeSession == nil,
              let panel = window,
              let visibleFrame = targetVisibleFrame else { return }
        resizeSession = BarResizeSession(
            initialPanelHeight: panel.frame.height,
            initialScreenY: edge.resizeY(screenPoint.y),
            visibleFrame: visibleFrame
        )
    }

    func updateBarResize(at screenPoint: NSPoint) {
        guard phase == .shown, let resizeSession else { return }
        applyResizeFrame(resizeSession.frame(atScreenY: edge.resizeY(screenPoint.y)))
    }

    func endBarResize(at screenPoint: NSPoint) {
        guard phase == .shown, let resizeSession else { return }
        let frame = resizeSession.frame(atScreenY: edge.resizeY(screenPoint.y))
        let persistedHeight = resizeSession.finalPersistedHeight(atScreenY: edge.resizeY(screenPoint.y))
        self.resizeSession = nil
        applyResizeFrame(frame)
        Settings.shared.barHeight = persistedHeight
    }

    func cancelBarResize() {
        guard let resizeSession else { return }
        self.resizeSession = nil
        guard phase == .shown else { return }
        applyResizeFrame(resizeSession.cancelledFrame)
    }

    func adjustBarHeight(by delta: CGFloat) {
        guard phase == .shown,
              resizeSession == nil,
              let panel = window,
              let visibleFrame = targetVisibleFrame else { return }
        let requested = Double(panel.frame.height + delta)
        let frame = BarResizeGeometry.panelFrame(for: requested, in: visibleFrame)
        applyResizeFrame(frame)
        Settings.shared.barHeight = Double(frame.height)
    }

    private func applyResizeFrame(_ frame: NSRect) {
        guard let panel = window, let content = panel.contentView,
              frame.width > 0, frame.height > 0 else { return }
        var positioned = frame
        if let vf = targetVisibleFrame, edge == .top { positioned.origin.y = vf.maxY - frame.height }
        panel.setFrame(positioned, display: true)
        content.frame = BarResizeGeometry.presentedContentFrame(
            panelSize: frame.size,
            bottomExtension: Self.contentBottomExtension
        )
    }

    func windowDidResignKey(_ notification: Notification) {
        guard !reordering, !AppController.shared.nativePaste.active, Settings.shared.hideOnClickOutside,
              phase == .shown,
              !AppController.shared.suppressAutoHide else { return }
        if mayRepair {
            spaceChanged()
            return
        }
        AppController.shared.hideBar()
    }
}
