import AppKit

// 固定的长页面样本。用不同的色块和文字检查预览的顺序、缩放与底部停靠。
@MainActor
private func colorSheet() -> Shot {
    let context = bitmap(1440, 2880)!
    context.scaleBy(x: 2, y: 2)
    context.setFillColor(NSColor.white.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: 720, height: 1440))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    defer { NSGraphicsContext.restoreGraphicsState() }
    func text(_ string: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ bold: Bool) {
        (string as NSString).draw(
            at: CGPoint(x: x, y: y),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular),
                .foregroundColor: NSColor(white: bold ? 0.12 : 0.39, alpha: 1),
            ])
    }
    text("自然色谱", 40, 1368, 31, true)
    text("COLOR STUDIES     /     VOL. 01", 41, 1340, 12, false)
    let groups: [(String, String, [Int])] = [
        ("晨雾", "MORNING MIST", [0x34536E, 0x7BA2B8, 0xA6CCDE, 0xD0E9F0]),
        ("山林", "PINE FOREST", [0x154946, 0x2D7F70, 0x6CB797, 0xC2DDB3]),
        ("潮汐", "TIDAL POOL", [0x193984, 0x1667C8, 0x43B2EE, 0x98E3F6]),
        ("沙丘", "SAND DUNES", [0x9F5526, 0xCE843D, 0xEEB958, 0xF9DF9B]),
        ("落日", "SUNSET", [0x9C2E50, 0xDA5251, 0xFF8154, 0xFFBD87]),
        ("暮色", "TWILIGHT", [0x413380, 0x7351B8, 0xAB86DE, 0xDDC3F0]),
    ]
    for (i, group) in groups.enumerated() {
        let y = CGFloat(1150 - i * 218)
        text("0\(i + 1)    \(group.0)", 40, y + 128, 20, true)
        text(group.1, 165, y + 132, 12, false)
        for (j, hex) in group.2.enumerated() {
            let x = CGFloat(40 + j * 162)
            let c = NSColor(
                srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
            c.setFill()
            NSBezierPath(roundedRect: CGRect(x: x, y: y + 25, width: 152, height: 90), xRadius: 9, yRadius: 9)
                .fill()
            text(String(format: "#%06X", hex), x, y, 12, false)
        }
    }
    return Shot(image: context.makeImage()!, scale: 2)
}

@MainActor
func previewTest() async throws {
    let source = colorSheet()
    let frame = CGRect(x: 0, y: 0, width: 720, height: 460)
    let session = ScrollSession(rect: frame, screen: NSScreen.atPointer)
    let w = Surface(title: "滚动中", size: CGSize(width: 772, height: 596), style: .borderless)
    defer { w.close() }
    w.backgroundColor = NSColor(srgbRed: 0.30, green: 0.44, blue: 0.59, alpha: 1)
    let page = NSImageView(frame: frame.offsetBy(dx: 26, dy: 110))
    let preview = session.preview
    preview.frame = page.frame.insetBy(dx: -2, dy: -2)
    preview.wantsLayer = true
    let controls = session.makeControls()
    controls.setFrameOrigin(CGPoint(x: 145, y: 24))
    for view in [page, preview, controls] { w.contentView!.addSubview(view) }
    var old = CGRect.zero
    for dy in [0, 160, 334, 506, 647, 825, 980] {
        let shot = source.crop(frame.offsetBy(dx: 0, dy: CGFloat(dy)))!
        page.image = shot.picture
        _ = try session.accept(shot)
        let new = preview.previewFrame
        check(
            preview.bounds.contains(new) && new.height > old.height
                && (old.isEmpty || (new.maxX == old.maxX && new.minY == old.minY)), "右下角缩略图向上增长 \(dy) pt")
        old = new
        if dy == 160 { try await renderWindow(w, name: "scroll-start") }
    }
    try await renderWindow(w, name: "scroll-preview")
    let thumb = preview.thumbnail!
    check(abs(thumb.size.height / thumb.size.width - 2) < 0.02, "预览显示完整页面")
    preview.reservedTop = 154
    preview.update(Stitcher(source)!)
    check(preview.previewFrame.maxY < preview.bounds.maxY - 154, "预览避让顶部控制条")
}
