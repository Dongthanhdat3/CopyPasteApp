import CoreGraphics

enum BarResizeGeometry {
    static let defaultHeight = 360.0
    static let minimumHeight = 200.0
    static let maximumHeight = 720.0
    static let defaultWidth = 228.0
    static let minimumWidth = 100.0
    static let maximumWidth = 560.0
    static let sideInset: CGFloat = 16

    static func normalizedPersistedHeight(_ value: Double) -> Double {
        guard value.isFinite else { return defaultHeight }
        return min(maximumHeight, max(minimumHeight, value.rounded()))
    }

    static func normalizedCardWidth(_ value: Double) -> Double {
        guard value.isFinite else { return defaultWidth }
        return min(maximumWidth, max(minimumWidth, value.rounded()))
    }

    // Older builds saved an offset and clamped the displayed result at 180 pt.
    static func legacyWidth(height: Double, offset: Double) -> Double {
        let proportional = (228 + (height - 360) * 0.8).rounded()
        return normalizedCardWidth(max(180, proportional + offset))
    }
}

enum PanelEdge: String, CaseIterable {
    case bottom, top, left, right
    var vertical: Bool { self == .left || self == .right }

    func frame(height: Double, cardWidth: Double, in screen: CGRect) -> CGRect {
        if vertical {
            let width = min(screen.width, BarResizeGeometry.normalizedCardWidth(cardWidth) + 2 * BarResizeGeometry.sideInset)
            return CGRect(x: self == .left ? screen.minX : screen.maxX - width,
                          y: screen.minY, width: width, height: screen.height)
        }
        let height = min(screen.height, BarResizeGeometry.normalizedPersistedHeight(height))
        return CGRect(x: screen.minX, y: self == .bottom ? screen.minY : screen.maxY - height,
                      width: screen.width, height: height)
    }

    func hidden(_ rect: CGRect) -> CGRect {
        rect.offsetBy(dx: self == .left ? -44 : self == .right ? 44 : 0,
                      dy: self == .bottom ? -44 : self == .top ? 44 : 0)
    }
}

/// Keep the original global mouse location fixed even as the window moves.
struct BarResizeSession {
    let edge: PanelEdge
    let initialFrame: CGRect
    let start: CGPoint
    let screen: CGRect

    func frame(at point: CGPoint) -> CGRect {
        let delta: CGFloat
        switch edge {
        case .bottom: delta = point.y - start.y
        case .top: delta = start.y - point.y
        case .left: delta = point.x - start.x
        case .right: delta = start.x - point.x
        }
        guard delta.isFinite else { return initialFrame }
        return frame(adjustingBy: delta)
    }

    func frame(adjustingBy delta: CGFloat) -> CGRect {
        edge.frame(height: initialFrame.height + delta,
                   cardWidth: initialFrame.width - 2 * BarResizeGeometry.sideInset + delta,
                   in: screen)
    }
}
