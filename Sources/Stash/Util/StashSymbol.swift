import AppKit

@MainActor func stashSymbol() -> NSImage {
    let icon = NSImage(size: NSSize(width:19,height:18), flipped:true) { _ in
        NSColor.black.setFill()
        NSBezierPath(roundedRect:NSRect(x:1.1,y:3.3,width:16.8,height:12.8),xRadius:1.8,yRadius:1.8).fill()
        for angle:CGFloat in [9,0,-10] {
            let paper = NSBezierPath(roundedRect:NSRect(x:-5,y:-5,width:10,height:10),xRadius:1.1,yRadius:1.1)
            var transform = AffineTransform()
            transform.translate(x:9.5+angle*0.18,y:7)
            transform.rotate(byDegrees:angle)
            paper.transform(using:transform)
            paper.lineWidth = 1.55
            NSGraphicsContext.current?.cgContext.setBlendMode(.clear)
            paper.stroke()
            NSGraphicsContext.current?.cgContext.setBlendMode(.normal)
            paper.fill()
        }
        let flap = NSBezierPath()
        flap.move(to:NSPoint(x:1.6,y:6))
        flap.line(to:NSPoint(x:8,y:6))
        flap.curve(to:NSPoint(x:12,y:8.3),controlPoint1:NSPoint(x:10,y:6),controlPoint2:NSPoint(x:10,y:8.3))
        flap.line(to:NSPoint(x:17.5,y:8.3))
        flap.curve(to:NSPoint(x:18.6,y:10),controlPoint1:NSPoint(x:18.3,y:8.3),controlPoint2:NSPoint(x:18.8,y:9))
        flap.line(to:NSPoint(x:18,y:14.5))
        flap.curve(to:NSPoint(x:16,y:16.4),controlPoint1:NSPoint(x:18,y:15.8),controlPoint2:NSPoint(x:17,y:16.4))
        flap.line(to:NSPoint(x:3,y:16.4))
        flap.curve(to:NSPoint(x:1,y:14.4),controlPoint1:NSPoint(x:2,y:16.4),controlPoint2:NSPoint(x:1,y:15.8))
        flap.line(to:NSPoint(x:0.4,y:7.6))
        flap.curve(to:NSPoint(x:1.6,y:6),controlPoint1:NSPoint(x:0.3,y:6.6),controlPoint2:NSPoint(x:0.6,y:6))
        flap.close()
        NSGraphicsContext.current?.cgContext.setBlendMode(.clear)
        flap.lineWidth = 2.4
        flap.stroke()
        flap.fill()
        NSGraphicsContext.current?.cgContext.setBlendMode(.normal)
        NSColor.black.withAlphaComponent(0.83).setFill()
        flap.fill()
        return true
    }
    icon.isTemplate = true
    icon.accessibilityDescription = "Sixtwo Stash"
    return icon
}
