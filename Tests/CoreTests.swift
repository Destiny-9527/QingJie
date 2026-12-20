import AppKit

func fixture(_ w: Int, _ h: Int, top: Int = 0, bottom: Int = 0, offset: Int = 0, paper: Bool = false) -> Shot {
    let c = bitmap(w, h)!
    let data = c.data!.assumingMemoryBound(to: UInt8.self)
    for y in 0..<h {
        let row = y < top ? y : y >= h - bottom ? 9000 + h - y : y + offset
        for x in 0..<w {
            let i = y * c.bytesPerRow + 4 * x
            let hash = (row * 389 + x * 17 + row * x * 7) ^ (row * 593 + x / 12)
            let white = paper && (row % 37 < 21 || x < 11 || x > 90 + (row / 37 * 13) % 65)
            let v = white ? 255 : (hash % 240)
            data[i] = UInt8(v)
            data[i + 1] = UInt8(v)
            data[i + 2] = UInt8(v)
            data[i + 3] = 255
        }
    }
    return Shot(image: c.makeImage()!, scale: 2)
}

func raw(_ shot: Shot) -> [UInt8] {
    let c = bitmap(shot.image.width, shot.image.height)!
    c.draw(shot.image, in: CGRect(x: 0, y: 0, width: c.width, height: c.height))
    let p = c.data!.assumingMemoryBound(to: UInt8.self)
    return (0..<c.height).flatMap { row in
        Array(UnsafeBufferPointer(start: p + row * c.bytesPerRow, count: c.width * 4))
    }
}

func check(_ ok: @autoclosure () -> Bool, _ name: String) {
    if !ok() {
        print("FAIL  " + name)
        exit(1)
    }
    print("PASS  " + name)
}

private final class TestAppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct CoreTests {
    @MainActor static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let delegate = TestAppDelegate()
        NSApp.delegate = delegate
        defer { withExtendedLifetime(delegate) { NSApp.delegate = nil } }
        for paper in [false, true] {
            func frame(_ offset: Int) -> Shot {
                fixture(188, 464, top: 40, bottom: 35, offset: offset, paper: paper)
            }
            let stack = Stitcher(frame(0))!
            let bounds = CGSize(width: 47, height: 180)
            let first = stack.preview(fitting: bounds)!
            check(first.size == CGSize(width: 47, height: 116), "首帧预览按比例缩小")
            check(stack.append(frame(0)) == .still, "静止去重")
            var y = 0
            for jump in [49, 115, 11, 209, 2, 132] {
                y += jump
                let result = stack.append(frame(y))
                check(result == .added(jump), "向下拼接 \(jump) 行 \(result)")
                let image = stack.preview(fitting: bounds)!
                check(
                    image.size.width <= bounds.width && image.size.height <= bounds.height
                        && abs(image.size.width - image.size.height * 188 / CGFloat(stack.height)) < 1,
                    "长图预览不越界且保持宽高比")
                let pixels = raw(image)
                check(
                    stride(from: 3, to: pixels.count, by: 4).allSatisfy { pixels[$0] == 255 },
                    "缩略图接缝无透明行")
            }
            let validPreview = raw(stack.preview(fitting: bounds)!)
            check(stack.append(frame(y - 46)) == .retry, "拒绝回滚")
            check(stack.append(frame(y + 625)) == .retry, "拒绝无重叠画面")
            check(raw(stack.preview(fitting: bounds)!) == validPreview, "未匹配时预览保持最后一次成功结果")
            let output = stack.finish()!
            check(output.image.height == y + 464 && output.scale == 2, "长图尺寸")
            let reference = fixture(188, 464 + y, top: 40, bottom: 35, paper: paper)
            check(raw(output) == raw(reference), "固定头尾及接缝逐像素一致")
            check(raw(stack.preview(fitting: output.size)!) == raw(reference), "预览与合成图方向和内容一致")
            let rounded = try Artwork(output).result(radius: 24)
            let pixels = raw(rounded)
            check(
                pixels[3] == 0 && pixels[pixels.count - 1] == 0 && pixels[(463 * 188) * 4 + 3] == 255,
                "长截图仅在整张图外沿裁角")
        }
        let base = fixture(200, 120)
        let part = base.crop(CGRect(x: 5, y: 9, width: 35, height: 25))!
        check(
            part.image.width == 70 && part.image.height == 50 && raw(part)[0] == raw(base)[(18 * 200 + 10) * 4],
            "Retina 裁剪")
        let doc = Artwork(base)
        let rounded = try doc.result(radius: 12)
        let rgba = raw(rounded)
        func alpha(_ x: Int, _ y: Int) -> UInt8 { rgba[(y * 200 + x) * 4 + 3] }
        check(
            alpha(0, 0) == 0 && alpha(199, 0) == 0 && alpha(0, 119) == 0 && alpha(199, 119) == 0
                && alpha(12, 0) == 0 && alpha(24, 0) == 255 && alpha(100, 60) == 255, "Retina 圆角半径和四角透明度")
        let rep = NSBitmapImageRep(data: try rounded.png())!
        check(
            rep.pixelsWide == 200 && rep.pixelsHigh == 120 && rep.colorAt(x: 0, y: 0)?.alphaComponent == 0,
            "圆角 PNG 尺寸与透明通道")
        let tiny = Artwork(base.crop(CGRect(x: 0, y: 0, width: 12, height: 8))!)
        let bigRadius = try tiny.result(radius: 64)
        let limited = try tiny.result(radius: 4)
        check(raw(limited) == raw(bigRadius), "圆角不超过短边一半")
        for tool in Tool.allCases where tool != .select {
            let mark = Mark(
                tool: tool, points: [CGPoint(x: 6, y: 4), CGPoint(x: 40, y: 20)],
                color: .red, width: 2, text: "测试")
            doc.add(mark)
            let output = try doc.result()
            let before = raw(base)
            let after = raw(output)
            check(
                after != before && after.suffix(200 * 45 * 4) == before.suffix(200 * 45 * 4),
                "\(tool.rawValue)位置与方向")
            doc.undo()
            let original = try doc.result()
            check(raw(original) == before, "撤销")
            doc.redo()
            let redone = try doc.result()
            check(raw(redone) == after, "重做")
            doc.undo()
        }
        let png = try base.png()
        check(NSBitmapImageRep(data: png)?.pixelsWide == 200, "PNG 回读")
        let board = NSPasteboard.withUniqueName()
        base.copy(to: board)
        check(
            board.data(forType: .png) != nil && board.canReadObject(forClasses: [NSImage.self], options: nil),
            "隔离剪贴板")
        rounded.copy(to: board)
        let copied = NSBitmapImageRep(data: board.data(forType: .png)!)!
        check(
            copied.colorAt(x: 0, y: 0)?.alphaComponent == 0
                && copied.colorAt(x: 100, y: 60)?.alphaComponent == 1, "复制圆角图片后剪贴板透明度正确")
        board.releaseGlobally()
        try translationTests()
        if CommandLine.arguments.contains("--integration") {
            try await translationIntegration()
            try await integrationTests()
        }
        try markEditingTests()
        try await interactionTests()
        print("全部检查完成")
    }
}
