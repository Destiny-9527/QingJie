import AppKit

// 按目标像素直接绘制每档图标，避免小尺寸边缘发虚。
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let s = CGFloat(pixels) / 1024
        NSGraphicsContext.current!.cgContext.scaleBy(x: s, y: s)
        let tile = NSBezierPath(
            roundedRect: NSRect(x: 94, y: 94, width: 836, height: 836), xRadius: 192, yRadius: 192)
        NSGradient(
            starting: NSColor(srgbRed: 0.05, green: 0.22, blue: 0.46, alpha: 1),
            ending: NSColor(srgbRed: 0.13, green: 0.62, blue: 0.86, alpha: 1))!.draw(in: tile, angle: 55)
        NSColor.white.setStroke()
        for (x, y) in [(-1.0, -1.0), (-1.0, 1.0), (1.0, -1.0), (1.0, 1.0)] {
            let path = NSBezierPath()
            path.lineWidth = 58
            path.lineCapStyle = .round
            path.move(to: CGPoint(x: 512 + 248 * x, y: 512 + 105 * y))
            path.line(to: CGPoint(x: 512 + 248 * x, y: 512 + 168 * y))
            path.curve(
                to: CGPoint(x: 512 + 168 * x, y: 512 + 248 * y),
                controlPoint1: CGPoint(x: 512 + 248 * x, y: 512 + 220 * y),
                controlPoint2: CGPoint(x: 512 + 220 * x, y: 512 + 248 * y))
            path.line(to: CGPoint(x: 512 + 105 * x, y: 512 + 248 * y))
            path.stroke()
        }
        NSColor(srgbRed: 0.48, green: 1, blue: 0.84, alpha: 1).setFill()
        let star = NSBezierPath()
        star.move(to: CGPoint(x: 512, y: 710))
        for (x, y) in [(704, 512), (512, 314), (320, 512), (512, 710)] {
            star.curve(
                to: CGPoint(x: x, y: y), controlPoint1: CGPoint(x: 512, y: 512),
                controlPoint2: CGPoint(x: 512, y: 512))
        }
        star.fill()
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        let name = ".build/AppIcon.iconset/icon_\(size)x\(size)\(suffix).png"
        try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: name))
    }
}
