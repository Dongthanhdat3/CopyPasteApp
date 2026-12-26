import CoreGraphics

enum PreviewCrop {
  // Only remove matched dark borders with a clear transition at both ends.
  // Work on a tiny grayscale copy; crop the preview, never the source file.
  static func removingBars(_ image: CGImage) -> CGImage {
    guard min(image.width, image.height) >= 96 else { return image }
    let side = 96
    guard
      let sample = CGContext(
        data: nil, width: side, height: side, bitsPerComponent: 8,
        bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
        bitmapInfo: CGImageAlphaInfo.none.rawValue),
      let bytes = sample.data?.assumingMemoryBound(to: UInt8.self)
    else { return image }
    let bounds = CGRect(x: 0, y: 0, width: side, height: side)
    sample.setFillColor(gray: 1, alpha: 1)
    sample.fill(bounds)
    sample.interpolationQuality = .low
    sample.draw(image, in: bounds)
    func border(_ horizontal: Bool) -> Int {
      func brightness(_ i: Int) -> Int {
        var bright = 0
        for j in 4..<(side - 4) {
          if bytes[horizontal ? i * side + j : j * side + i] > 20 { bright += 1 }
        }
        return bright
      }
      var n = 0
      while n < 24 && brightness(n) <= 2 && brightness(side - 1 - n) <= 2 { n += 1 }
      guard n >= 2, n < 24, brightness(n + 2) > 15, brightness(side - n - 3) > 15 else { return 0 }
      return n
    }
    let y = border(true)
    let x = border(false)
    guard x + y > 0 else { return image }
    func inset(_ count: Int, _ size: Int) -> CGFloat {
      count == 0 ? 0 : ceil(CGFloat(size) * (CGFloat(count) + 0.5) / CGFloat(side))
    }
    let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
    return image.cropping(to: rect.insetBy(dx: inset(x, image.width), dy: inset(y, image.height)))
      ?? image
  }
}
