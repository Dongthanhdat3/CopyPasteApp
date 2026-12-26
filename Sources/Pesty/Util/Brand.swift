import AppKit
import SwiftUI

@MainActor enum Brand {
  private static var cache = [String: Color]()
  private static let brands = [
    "com.apple.dt.xcode": "#087FF1", "com.googlecode.iterm2": "#202629",
    "com.mitchellh.ghostty": "#255ADA",
    "dev.warp.warp-stable": "#242831", "dev.zed.zed": "#237BC4",
    "com.todesktop.230313mzl4w4u92": "#292833",
    "com.apple.iwork.pages": "#ED8717", "com.apple.iwork.numbers": "#25AC58",
    "com.apple.iwork.keynote": "#2589E4",
    "com.apple.screencontinuity": "#087CFF", "com.apple.safari": "#0089ED",
    "com.apple.mail": "#0086FA",
    "com.apple.finder": "#1687EC", "com.apple.mobilenotes": "#E7A300", "com.apple.notes": "#E9A900",
    "com.apple.mobilecal": "#FA3945", "com.apple.ical": "#FF3946",
    "com.apple.mobileSMS".lowercased(): "#25BA53",
    "com.apple.music": "#F72458", "com.apple.podcasts": "#BD31DC", "com.apple.photos": "#F03B63",
    "com.openai.codex": "#242732", "com.openai.chat": "#20232D",
    "com.anthropic.claudefordesktop": "#DA6847", "com.brave.browser": "#F34818",
    "com.microsoft.word": "#2164CE", "com.microsoft.excel": "#13804D",
    "com.microsoft.powerpoint": "#DF492B",
    "com.google.chrome": "#2877E5", "com.microsoft.vscode": "#0088DE",
    "com.tdesktop.telegram": "#1998DC",
    "com.figma.desktop": "#29292C", "com.tinyspeck.slackmacgap": "#53154E",
    "us.zoom.xos": "#2578F7",
    "com.vng.zalo": "#1269F6", "com.apple.terminal": "#282A30",
  ]
  static func color(_ id: String?) -> Color {
    guard let id else { return .gray }
    if let color = cache[id] { return color }
    let color =
      brands[id.lowercased()].flatMap { Color(hex: $0) }
      ?? sample(AppIconProvider.icon(forBundleID: id))
    cache[id] = color
    return color
  }
  private static func sample(_ icon: NSImage) -> Color {
    guard
      let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
      ),
      let context = NSGraphicsContext(bitmapImageRep: rep)
    else { return .gray }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    icon.draw(in: NSMakeRect(0, 0, 32, 32))
    NSGraphicsContext.restoreGraphicsState()
    var bins = [Int: (weight: CGFloat, h: CGFloat, s: CGFloat, b: CGFloat)]()
    for y in 3..<29 {
      for x in 3..<29 {
        guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.75
        else { continue }
        let h = c.hueComponent
        let s = c.saturationComponent
        let b = c.brightnessComponent
        guard s > 0.22, b > 0.27 else { continue }
        let i = Int(h * 24)
        var v = bins[i] ?? (0, 0, 0, 0)
        let w = s * s * b
        v.weight += w
        v.h += h * w
        v.s += s * w
        v.b += b * w
        bins[i] = v
      }
    }
    guard let v = bins.values.max(by: { $0.weight < $1.weight }), v.weight > 2 else {
      return Color(red: 0.19, green: 0.21, blue: 0.26)
    }
    return Color(
      hue: Double(v.h / v.weight), saturation: Double(max(0.63, v.s / v.weight)),
      brightness: Double(min(0.89, max(0.49, v.b / v.weight))))
  }
}
