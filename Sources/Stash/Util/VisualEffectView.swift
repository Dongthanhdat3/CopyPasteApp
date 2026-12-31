import SwiftUI

struct VisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blending: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = blending
        v.state = .active
        v.isEmphasized = true
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blending
    }
}

@available(macOS 26.0, *)
private struct ClearGlass: NSViewRepresentable {
    let radius: CGFloat

    func makeNSView(context: Context) -> NSGlassEffectView {
        let view = NSGlassEffectView()
        view.style = .clear
        view.appearance=NSAppearance(named:.darkAqua)
        view.contentView=NSView()
        view.cornerRadius = radius
        return view
    }

    func updateNSView(_ view: NSGlassEffectView, context: Context) {
        view.cornerRadius = radius
    }
}

struct CPBackdrop: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    private let settings = Settings.shared

    var body: some View {
        let level = pow(settings.glassTransparency / 100, 0.76)
        let base = Color(nsColor: .windowBackgroundColor)
        ZStack {
            if settings.liquidGlass && !reduceTransparency && level > 0 {
                if #available(macOS 26.0, *) {
                    ClearGlass(radius: Theme.cornerRadius)
                } else {
                    VisualEffectView(material:.hudWindow)
                }
                let shade = Color(white:0.065)
                LinearGradient(stops: [
                    .init(color:shade.opacity(1-0.55*level),location:0),
                    .init(color:shade.opacity(1-0.60*level),location:0.24),
                    .init(color:shade.opacity(1-0.80*level),location:0.63),
                    .init(color:shade.opacity(1-0.71*level),location:1)
                ],startPoint:.top,endPoint:.bottom)
                RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                    .strokeBorder(LinearGradient(colors:[.white.opacity(0.42),.white.opacity(0.12),.white.opacity(0.22)],
                       startPoint:.topLeading,endPoint:.bottomTrailing),lineWidth:0.75)
            } else {
                base
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// Use the same lens for type filters, app filters and pinboards.
struct FilterLens: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduced

    @ViewBuilder func body(content: Content) -> some View {
        let preferences = Settings.shared
        if #available(macOS 26.0, *), preferences.liquidGlass,
           preferences.glassTransparency > 0, !reduced {
            content.background {
                Capsule().fill(.white.opacity(0.105))
                    .opacity(preferences.glassTransparency / 100)
                    .allowsHitTesting(false)
            }
        } else {
            content
        }
    }
}
