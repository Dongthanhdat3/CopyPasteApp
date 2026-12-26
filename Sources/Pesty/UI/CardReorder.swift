import SwiftUI

@MainActor enum CardMove {
  static func placement(primary:UUID, group:Set<UUID>, target:UUID, fraction:CGFloat, store:ClipboardStore) -> Bool {
    guard let start = store.visiblePosition(of: primary),
      let end = store.visiblePosition(of: target) else { return fraction >= 0.5 }
    let rows = store.visibleItems
    if end > start {
      if end > 0 && group.contains(rows[end - 1].id) { return true }
      return fraction >= 0.33
    }
    if end + 1 < rows.count && group.contains(rows[end + 1].id) { return false }
    return fraction > 0.67
  }
}

// Register visible cell geometry without intercepting the card's actions.
private final class CardFrame: NSView {
  static let live = NSHashTable<CardFrame>.weakObjects()
  var id = UUID()
  var frameInWindow: NSRect { convert(bounds, to: nil) }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window != nil { Self.live.add(self) } else { Self.live.remove(self) }
  }
}
private struct CardAnchor: NSViewRepresentable {
  let id: UUID
  func makeNSView(context: Context) -> CardFrame {
    let view = CardFrame()
    view.id = id
    return view
  }
  func updateNSView(_ view: CardFrame, context: Context) { view.id = id }
}

@Observable @MainActor final class CardTracking {
  static let shared = CardTracking()
  private(set) var target: UUID?
  private(set) var trailing = false
  @ObservationIgnored private var down: NSEvent?
  @ObservationIgnored private var primary: UUID?
  @ObservationIgnored private var source: BarSource?
  @ObservationIgnored private var moving: Set<UUID> = []
  @ObservationIgnored private var ghost: NSImageView?
  @ObservationIgnored private var origin = NSRect.zero
  @ObservationIgnored private var edgeTimer: Timer?
  @ObservationIgnored private var point = NSPoint.zero
  private var store: ClipboardStore { .shared }

  func reset() {
    edgeTimer?.invalidate()
    edgeTimer = nil
    down = nil
    primary = nil
    source = nil
    moving = []
    target = nil
    ghost?.removeFromSuperview()
    ghost = nil
  }

  // Buffer only the start of a card press. A click still goes to the original
  // gestures, and a drag out of the bar keeps the original data provider.
  func route(_ event: NSEvent, in panel: BarPanel, forward: (NSEvent) -> Void) {
    switch event.type {
    case .leftMouseDown:
      reset()
      let pt = event.locationInWindow
      guard !event.modifierFlags.contains(.control), store.pendingRows == nil,
        !store.pickingApps, let view = CardFrame.live.allObjects.first(where: {
          $0.window === panel && !$0.isHiddenOrHasHiddenAncestor && $0.frameInWindow.contains(pt)
        }), store.visiblePosition(of: view.id) != nil else { forward(event); return }
      down = event
      origin = view.frameInWindow
      primary = view.id
      source = store.source
      let group = store.multiSelectedIDs
      moving = group.contains(view.id) ? group : [view.id]
    case .leftMouseDragged, .leftMouseUp:
      guard let down, let primary, let source, let root = panel.contentView else {
        forward(event); return
      }
      point = event.locationInWindow
      let dx = point.x - down.locationInWindow.x
      let dy = point.y - down.locationInWindow.y
      let released = event.type == .leftMouseUp
      if ghost == nil && max(abs(dx),abs(dy)) < 5 {
        if released { reset(); forward(down); forward(event) }
        return
      }
      if (ghost == nil && abs(dy) > abs(dx)) || point.y > origin.maxY + 12 || point.y < origin.minY - 12 {
        reset()
        forward(down)
        forward(event)
        return
      }
      guard store.source == source, store.pendingRows == nil else { reset(); return }
      if ghost == nil { lift(root) }
      let pos = root.convert(origin.offsetBy(dx: dx, dy: dy), from: nil).origin
      ghost?.setFrameOrigin(pos)
      updateTarget(panel)
      if released {
        let id = target, after = trailing
        let group = moving
        reset()
        guard let id else { return }
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        withAnimation(reduced ? nil : .spring(response: 0.27, dampingFraction: 0.94)) {
          _ = store.reorder(group, from: source, at: id, after: after, primary: primary)
        }
      } else if edgeTimer == nil {
        let timer = Timer(timeInterval: 1.0/60, repeats: true) { [weak self, weak panel] _ in
          MainActor.assumeIsolated {
            guard let self, let panel else { return }
            self.scrollIfNeeded(panel)
          }
        }
        edgeTimer = timer
        RunLoop.main.add(timer, forMode: .common)
      }
    default: forward(event)
    }
  }

  private func lift(_ root: NSView) {
    let rect = root.convert(origin, from: nil)
    let floating = NSImageView(frame: rect)
    if let bitmap = root.bitmapImageRepForCachingDisplay(in: rect) {
      root.cacheDisplay(in: rect, to: bitmap)
      let image = NSImage(size: rect.size)
      image.addRepresentation(bitmap)
      floating.image = image
    }
    floating.wantsLayer = true
    floating.layer?.cornerRadius = Theme.cardCorner
    floating.layer?.masksToBounds = true
    floating.alphaValue = 0.84
    if moving.count > 1 {
      let count = NSTextField(labelWithString: String(moving.count))
      count.font = .systemFont(ofSize: 14, weight: .bold)
      count.textColor = .white
      count.alignment = .center
      count.frame = NSRect(x: rect.width - 51, y: rect.height - 44, width: 44, height: 26)
      count.wantsLayer = true
      count.layer?.backgroundColor = NSColor.systemBlue.cgColor
      count.layer?.cornerRadius = 13
      floating.addSubview(count)
    }
    root.addSubview(floating)
    ghost = floating
  }

  private func updateTarget(_ panel: BarPanel) {
    guard let primary else { return }
    let x = point.x
    let frames = CardFrame.live.allObjects.filter { $0.window === panel && !$0.isHiddenOrHasHiddenAncestor }
    guard let closest = frames.min(by: {
      abs($0.frameInWindow.midX - x) < abs($1.frameInWindow.midX - x)
    }), !moving.contains(closest.id) else { target = nil; return }
    let frame = closest.frameInWindow
    let fraction = (x - frame.minX) / max(1,frame.width)
    let after = CardMove.placement(primary: primary, group: moving, target: closest.id, fraction: fraction, store: store)
    if target != closest.id || after != trailing {
      trailing = after
      target = closest.id
    }
  }

  private func scrollIfNeeded(_ panel: BarPanel) {
    let width = panel.frame.width
    let x = point.x
    let speed = x < 42 ? x - 42 : max(0, x - width + 42)
    guard speed != 0, let scroll = CardFrame.live.allObjects.first(where: { $0.window === panel })?.enclosingScrollView,
      let document = scroll.documentView else { return }
    let clip = scroll.contentView
    let limit = max(0, document.frame.width - clip.bounds.width)
    let next = max(0, min(limit, clip.bounds.minX + max(-15, min(15, speed * 0.35))))
    guard next != clip.bounds.minX else { return }
    clip.scroll(to: NSPoint(x: next, y: clip.bounds.minY))
    scroll.reflectScrolledClipView(clip)
    updateTarget(panel)
  }
}

struct CardReorder: ViewModifier {
  let item: ClipItem
  @Environment(\.accessibilityReduceMotion) private var reduced
  func body(content: Content) -> some View {
    let tracking = CardTracking.shared
    let active = tracking.target == item.id
    let after = tracking.trailing
    let shift: CGFloat = !active || reduced ? 0 : (after ? -7 : 7)
    content
      .offset(x: shift)
      .animation(reduced ? nil : .spring(response: 0.19, dampingFraction: 0.93), value: shift)
      .background(CardAnchor(id: item.id))
      .overlay(alignment: after ? .trailing : .leading) {
        if active {
          Capsule().fill(Theme.selection).frame(width: 3).padding(.vertical, 8)
            .offset(x: (after ? 1 : -1) * Theme.cardSpacing / 2)
            .allowsHitTesting(false).accessibilityHidden(true)
        }
      }
      .onDrag { ClipDragProvider.make(for: item) }
  }
}
