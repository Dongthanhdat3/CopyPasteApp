import CoreGraphics
import Foundation

// Estimate the paper/canvas on a small, transient copy. All coordinates passed
// to the cropper are in the verified window's top-left coordinate system.
enum DocumentCanvas {
  static func refine(_ image: CGImage, size: CGSize, url: URL, region: CGRect?, fallback: CGRect) -> CGRect {
    let design = BrowserSubject.designKey(url) != nil
    let docs = url.host == "docs.google.com" && url.path.hasPrefix("/document/")
    let slides = url.host == "docs.google.com" && url.path.hasPrefix("/presentation/")
    guard docs || slides || design, size.width >= 480, size.height >= 420 else { return fallback }
    if let region, region.width >= 200 || region.minY < size.height * 0.72 { return fallback }
    let w = 360, h = 300
    guard let sample = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,
          space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue),
          let data = sample.data?.assumingMemoryBound(to:UInt8.self) else { return fallback }
    sample.interpolationQuality = .medium
    sample.draw(image, in:CGRect(x:0,y:0,width:w,height:h))
    func gray(_ x:Int,_ y:Int) -> Int { Int(data[y*w+x]) }
    let dx = size.width/CGFloat(w), dy = size.height/CGFloat(h)
    let top = Int(ceil((design ? 166 : 248)/dy))
    let end = Int((size.height - (design ? 119 : docs ? 26 : 75))/dy)
    guard end > top + 28 else { return fallback }
    if docs {
      // Look for a persistent white margin after the tab/outline pane.
      // A fixed center crop loses most of the page in split-screen mode.
      let left = (4..<(w/2)).first { x in
        var edge = 0
        for y in top..<end where gray(x-2,y) < 253 && gray(x,y) >= 254 && gray(x+2,y) >= 254 { edge += 1 }
        return edge*4 > (end-top)*3
      }
      guard let left else { return fallback }
      let x = CGFloat(left)*dx
      let width = min(806, size.width-x-24, (size.height-274)*1.72)
      guard width >= 230 else { return fallback }
      return CGRect(x:x,y:252,width:width,height:width/1.72)
    }

    // A dark or saturated slide on a light editor background has a continuous
    // band across the center. Restrict both projections to the main canvas.
    let center = Int((size.width/2 + (design ? 36 : 65))/dx)
    let mid = (top+end)/2
    func run(_ range: Range<Int>, near point: Int, matches: (Int)->Bool) -> Range<Int>? {
      guard range.contains(point), matches(point) else { return nil }
      var a = point, b = point+1
      while a > range.lowerBound && matches(a-1) { a -= 1 }
      while b < range.upperBound && matches(b) { b += 1 }
      return a..<b
    }
    let xRange = max(1,Int((design ? 74 : min(210,size.width*0.31))/dx))..<(w-2)
    guard let columns = run(xRange, near:center, matches:{ x in
      (mid-12...mid+12).filter { gray(x,$0) < 227 }.count >= 14
    }), columns.count >= w/3,
      let rows = run(top..<end, near:mid, matches:{ y in
        columns.filter { gray($0,y) < 227 }.count * 2 >= columns.count
      }) else { return fallback }
    let rect = CGRect(x:CGFloat(columns.lowerBound)*dx,y:CGFloat(rows.lowerBound)*dy,
                      width:CGFloat(columns.count)*dx,height:CGFloat(rows.count)*dy)
    guard rect.height >= 90, (1.05...2.1).contains(rect.width/rect.height) else { return fallback }
    // If Canva exposed a small first-page button, only upgrade to the large
    // canvas when it is actually showing the same design page.
    if let region {
      guard design, CGRect(origin:.zero,size:size).contains(region),
            abs(region.width/region.height - rect.width/rect.height) < 0.22 else { return fallback }
      func value(_ frame:CGRect,_ i:Int,_ j:Int) -> Int {
        let x = Int((frame.minX + frame.width*CGFloat(i)/10)/dx)
        let y = Int((frame.minY + frame.height*CGFloat(j)/8)/dy)
        return gray(x,y)
      }
      var near = 0
      for i in 1...9 { for j in 1...7 {
        if abs(value(region,i,j)-value(rect,i,j)) < 37 { near += 1 }
      }}
      guard near >= 42 else { return fallback }
    }
    return rect
  }
}
