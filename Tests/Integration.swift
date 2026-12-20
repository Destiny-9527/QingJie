import AppKit
import ScreenCaptureKit
import SwiftUI

@MainActor
func sampleText() -> Shot {
    let context = bitmap(1440, 920)!
    context.setFillColor(NSColor.white.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: 1440, height: 920))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    for (i, title) in ["本地截图工具", "Local screenshot 2026"].enumerated() {
        (title as NSString).draw(
            at: CGPoint(x: 128, y: 680 - 110 * i),
            withAttributes: [
                .font: NSFont.systemFont(ofSize: 68, weight: .medium),
                .foregroundColor: NSColor.black,
            ])
    }
    NSGraphicsContext.restoreGraphicsState()
    return Shot(image: context.makeImage()!, scale: 2)
}

@MainActor
func interactionTests() async throws {
    let base = sampleText()
    let gradient = bitmap(1440, 920)!
    let tint = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        colors: [
            NSColor.systemBlue.cgColor, NSColor.systemTeal.cgColor, NSColor.systemIndigo.cgColor,
            NSColor.systemPurple.cgColor,
        ] as CFArray,
        locations: nil)!
    gradient.drawLinearGradient(
        tint, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 1440, y: 450),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    let box = CGRect(x: 38, y: 44, width: 637, height: 297)
    gradient.draw(base.crop(box)!.image, in: CGRect(x: 76, y: 238, width: 1274, height: 594))
    let sample = Shot(image: gradient.makeImage()!, scale: 2)
    let window = Surface(title: "画布自测", size: sample.size, style: [.borderless])
    let hit = WindowHit(id: 45, rect: CGRect(x: 40, y: 40, width: 500, height: 211))
    let domain = "local.qingjie.corners." + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let canvas = Canvas(sample, mode: .area, hits: [hit], preferences: defaults)
    window.contentView = canvas
    defer { window.close() }
    func send(_ type: NSEvent.EventType, _ p: CGPoint) {
        let event = NSEvent.mouseEvent(
            with: type, location: canvas.convert(p, to: nil), modifierFlags: [], timestamp: 1,
            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        switch type {
        case .leftMouseDown: canvas.mouseDown(with: event)
        case .leftMouseUp: canvas.mouseUp(with: event)
        default: canvas.mouseDragged(with: event)
        }
    }
    func drag(_ start: CGPoint, _ end: CGPoint) {
        send(.leftMouseDown, start)
        if start != end { send(.leftMouseDragged, end) }
        send(.leftMouseUp, end)
    }
    let click = CGPoint(x: 80, y: 80)
    drag(click, click)
    check(canvas.art?.base.size == hit.rect.size, "点击自动选窗")
    drag(CGPoint(x: 675, y: 341), CGPoint(x: 38, y: 44))
    check(canvas.art?.base.size == CGSize(width: 637, height: 297), "反向拖动框选")
    let toolbox = canvas.subviews.compactMap { $0 as? CaptureBar }.first!
    let icons = toolbox.subviews.compactMap { $0 as? ActionButton }
    check(icons.count == 16 && icons.allSatisfy { $0.image != nil && !$0.isHidden }, "框选后单排 16 个图标")
    check(toolbox.frame.size == CGSize(width: 524, height: 40) && toolbox.styles.isHidden, "主工具栏尺寸及初始状态")
    check(
        icons.last?.toolTip == Command.copy.rawValue && icons.dropLast().last?.toolTip == Command.save.rawValue,
        "保存与确认的位置")
    if #available(macOS 26.0, *) {
        let editor = Canvas(sample)
        let editorTools = Toolbox(canvas: editor)
        check(editorTools.subviews.contains { $0 is NSGlassEffectContainerView }, "独立编辑器保留玻璃工具栏")
    }
    let hint = canvas.subviews.compactMap { $0 as? CaptureHint }.first!
    check(hint.hitTest(hint.frame.origin) == nil, "尺寸文字不拦截鼠标")
    check(hint.frame.minX == box.minX && hint.frame.maxY < box.minY, "尺寸条位于选区左上方")
    let slider = hint.subviews.compactMap { $0 as? NSSlider }.first!
    let knob = hint.convert(CGPoint(x: slider.frame.midX, y: slider.frame.midY), to: canvas)
    check(hint.hitTest(knob) === slider, "尺寸条滑块可用")
    if CommandLine.arguments.contains("--integration") && CGPreflightScreenCaptureAccess() {
        try await renderWindow(window, name: "selection")
    }
    icons.first { $0.toolTip == Tool.arrow.rawValue }?.performClick(nil)
    check(canvas.tool == .arrow && !toolbox.styles.isHidden, "选择箭头显示样式条")
    let styleButtons = toolbox.styles.subviews.compactMap { $0 as? ActionButton }
    check(styleButtons.count == 13 && canvas.bounds.contains(toolbox.styles.frame), "四档粗细、九种颜色完整显示")
    styleButtons[2].performClick(nil)
    styleButtons.first { $0.toolTip == "蓝色" }?.performClick(nil)
    check(canvas.thickness == 5 && canvas.ink == .systemBlue, "切换颜色和线宽")
    styleButtons[1].performClick(nil)
    styleButtons.first { $0.toolTip == "红色" }?.performClick(nil)
    drag(CGPoint(x: 570, y: 235), CGPoint(x: 414, y: 157))
    check(canvas.art?.marks.count == 1, "拖动标注")
    icons.first { $0.toolTip == Command.undo.rawValue }?.performClick(nil)
    check(canvas.art?.marks.isEmpty == true, "工具栏撤销")
    icons.first { $0.toolTip == Command.redo.rawValue }?.performClick(nil)
    check(canvas.art?.marks.count == 1, "工具栏重做")
    check(!toolbox.isHidden && canvas.bounds.contains(toolbox.frame), "浮动工具栏在屏幕内")
    if CommandLine.arguments.contains("--integration") && CGPreflightScreenCaptureAccess() {
        try await renderWindow(window, name: "canvas")
    }
    slider.doubleValue = 0.8
    slider.sendAction(slider.action, to: slider.target)
    check(abs(hint.shade - 0.8) < 0.001, "遮罩深度可调")
    var output: Shot?
    canvas.onCommand = { command, shot, _ in if command == .copy { output = shot } }
    icons.first { $0.toolTip == Command.copy.rawValue }?.performClick(nil)
    check(output?.image.width == 1274 && output?.image.height == 594, "导出原像素尺寸")
    let expected = Artwork(sample.crop(CGRect(x: 38, y: 44, width: 637, height: 297))!)
    expected.add(
        Mark(
            tool: .arrow, points: [CGPoint(x: 532, y: 191), CGPoint(x: 376, y: 113)], color: .systemRed,
            width: 3))
    let reference = try expected.result()
    check(raw(output!) == raw(reference), "遮罩、工具栏、尺寸提示和边框不进入导出图像")
    canvas.run(.undo)
    slider.doubleValue = 0.47
    slider.sendAction(slider.action, to: slider.target)
    func radiusSlider(in view: NSView) -> NSSlider {
        let control = view.subviews.compactMap { $0 as? RadiusControl }.first!
        return control.subviews.compactMap { $0 as? NSSlider }.first!
    }
    func moveSlider(_ slider: NSSlider, to value: Double) {
        slider.doubleValue = value
        slider.sendAction(slider.action, to: slider.target)
    }
    let shotSlider = radiusSlider(in: hint)
    let handle = shotSlider.convert(CGPoint(x: 20, y: 10), to: canvas)
    check(hint.hitTest(handle) === shotSlider, "截图圆角滑块可拖动")
    moveSlider(shotSlider, to: 28)
    check(canvas.radius == 28 && hint.shade == 0.47, "圆角与遮罩独立调节")
    canvas.run(.copy)
    check(output!.dimensions == "1274 × 594" && raw(output!)[3] == 0, "无标注复制保留圆角")
    icons.first { $0.toolTip == Tool.box.rawValue }!.performClick(nil)
    let markSlider = radiusSlider(in: toolbox.styles)
    check(
        !markSlider.isHiddenOrHasHiddenAncestor && canvas.bounds.contains(toolbox.styles.frame),
        "矩形工具显示独立圆角设置")
    drag(CGPoint(x: 54, y: 73), CGPoint(x: 267, y: 127))
    let straight = try canvas.art!.result()
    moveSlider(markSlider, to: 16)
    let curved = try canvas.art!.result()
    check(
        raw(straight) != raw(curved) && canvas.art?.marks.last?.radius == 16 && canvas.radius == 28,
        "已画矩形实时调节圆角")
    if CommandLine.arguments.contains("--integration") && CGPreflightScreenCaptureAccess() {
        try await renderWindow(window, name: "corners")
    }
    canvas.run(.undo)
    canvas.run(.redo)
    let restored = try canvas.art!.result()
    check(raw(restored) == raw(curved), "重做保留矩形圆角")
    canvas.onCommand = { command, shot, _ in if command == .pin { output = shot } }
    canvas.run(.pin)
    let roundedMark = try canvas.art!.result(radius: 28)
    check(raw(output!) == raw(roundedMark), "贴图应用截图与矩形两种圆角")
    let editor = Canvas(sample, preferences: defaults)
    check(editor.radius == 28 && editor.boxRadius == 16, "独立编辑器记住两种半径")
    let panel = Toolbox.cornerControls(for: editor)
    moveSlider(radiusSlider(in: panel), to: 20)
    check(
        editor.radius == 20 && editor.boxRadius == 16 && Toolbox(canvas: editor).frame.width <= 686,
        "编辑器圆角面板独立调节，工具栏适配最小窗口")
    let longCanvas = Canvas(sample, mode: .long, preferences: defaults)
    check(longCanvas.radius == 20, "长截图沿用截图圆角")
    let ocr = Canvas(sample, mode: .ocr, preferences: defaults)
    check(ocr.radius == 0, "直接识字不裁掉四角")
    moveSlider(shotSlider, to: 0)
    canvas.run(.pin)
    check(raw(output!) == raw(curved), "滑块归零恢复原边缘")
    drag(CGPoint(x: 110, y: 73), CGPoint(x: 110, y: 129))
    drag(CGPoint(x: 267, y: 156), CGPoint(x: 414, y: 156))
    let adjusted = Artwork(sample.crop(box)!)
    adjusted.add(
        Mark(
            tool: .box, points: [CGPoint(x: 16, y: 85), CGPoint(x: 376, y: 139)],
            color: .systemRed, width: 3, radius: 16))
    let clean = try adjusted.result()
    canvas.run(.pin)
    check(raw(output!) == raw(clean), "红框移动和拉伸后贴图逐像素一致，不输出控制点或原位置红框")
    canvas.onCommand = { command, shot, _ in if command == .copy { output = shot } }
    canvas.run(.copy)
    check(raw(output!) == raw(clean), "复制不包含选中标注的控制点")
    if CommandLine.arguments.contains("--integration") && CGPreflightScreenCaptureAccess() {
        try await renderWindow(window, name: "mark-moved")
    }
    toolbox.place(near: CGRect(x: 105, y: 220, width: 500, height: 235), in: canvas.bounds)
    check(toolbox.frame.maxY < 194 && toolbox.styles.frame.maxY < toolbox.frame.minY, "选区贴底时工具栏和样式条在上方展开")
    let result = try TextReader.read(sample.image)
    print("OCR 样本", result.replacingOccurrences(of: "\n", with: " / "))
    check(result.contains("截图") && result.contains("2026"), "中英文识别")
    check(
        TextReader.suggestedTarget("English text about a beautiful morning") == "zh-Hans"
            && TextReader.suggestedTarget("你好，这是一个本地截图工具。") == "en", "中英文翻译目标")
}

@MainActor
func integrationTests() async throws {
    let domain = "local.qingjie.test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let keys = Shortcuts(store: defaults)
    defer { keys.pause() }
    print("本次可注册的默认快捷键", CaptureMode.allCases.filter(keys.active).map { keys.shortcut($0).label })
    check(!keys.set(keys.shortcut(.long), for: .area), "防止快捷键冲突")
    let testKey = Shortcut(code: 37, modifiers: UInt32(0x0100 | 0x0800 | 0x1000))
    check(keys.set(testKey, for: .area) && keys.shortcut(.area) == testKey, "修改与回读快捷键")
    keys.reset()
    check(keys.shortcut(.area) == .standard(.area), "还原快捷键")
    guard CGPreflightScreenCaptureAccess() else {
        print("SKIP 未获得测试进程的屏幕录制权限")
        return
    }

    // 只指定测试进程自己创建的窗口，绝不读取整屏或其他应用的像素。
    let test = sampleText()
    let win = Surface(title: "轻截自测图", size: test.size, style: .borderless)
    let view = NSImageView(frame: CGRect(origin: .zero, size: test.size))
    view.image = test.picture
    win.contentView = view
    win.setFrameOrigin(NSScreen.atPointer.visibleFrame.origin)
    win.orderBack(nil)
    defer { win.close() }
    try await Task.sleep(for: .milliseconds(280))
    let available = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
    guard
        let target = available.windows.first(where: {
            $0.windowID == CGWindowID(win.windowNumber)
                && $0.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier
        })
    else { throw CocoaError(.fileReadUnknown) }
    let capture = try await CaptureSource(window: target).capture()
    let ocr = try TextReader.read(capture.image)
    check(ocr.contains("2026") && ocr.contains("截图"), "真实窗口取屏 → OCR \(capture.dimensions)")
    try await scrollCaptureTest(in: win, imageView: view, target: target)
    let prefs = Preferences(keys)
    NSApp.applicationIconImage = NSImage(contentsOfFile: ".build/AppIcon.icns") ?? NSApp.applicationIconImage
    let settings = prefs.makeWindow()
    defer { settings.close() }
    try await renderWindow(settings, name: "settings")
    try await renderSettings()
    let reader = TextPanel.makeWindow(test, translate: false)
    defer { reader.close() }
    reader.setContentSize(reader.contentMinSize)
    try await renderWindow(reader, name: "reader")
    let scrolling = ScrollSession(rect: .zero, screen: NSScreen.atPointer)
    let strip = scrolling.makeControls()
    let panel = Surface(title: "长截图测试", size: strip.frame.size, style: .borderless)
    panel.contentView = strip
    defer { panel.close() }
    try await renderWindow(panel, name: "scroll")
    try await previewTest()

}

@MainActor
func scrollCaptureTest(in win: Surface, imageView: NSImageView, target: SCWindow) async throws {
    let source = CaptureSource(window: target)
    let scene = fixture(1440, 1520, top: 0, bottom: 0, paper: false)
    var stack: Stitcher?
    for dy in [0, 58, 146, 254] {
        let crop = scene.crop(CGRect(x: 0, y: dy, width: 720, height: 460))!
        imageView.image = crop.picture
        imageView.displayIfNeeded()
        win.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(220))
        let shot = try await source.capture()
        if let stack {
            let result = stack.append(shot)
            print("模拟滚动", dy, "pt", result)
            check(stack.height == shot.image.height + Int(CGFloat(dy) * shot.scale), "窗口连续取帧后拼接 \(dy) pt")
            let thumbnail = stack.preview(fitting: CGSize(width: 180, height: 460))!
            check(abs(thumbnail.size.height - (460 + CGFloat(dy)) / 4) < 1, "取屏时预览随拼接增长")
        } else {
            stack = Stitcher(shot)
        }
    }
    check(stack?.finish()?.image.height == Int(714 * source.scale), "多帧取屏和长图合成")
}

@MainActor
func renderSettings() async throws {
    let hosting = NSHostingView(rootView: AISettingsView {})
    let w = Surface(title: "轻截 · 翻译设置", size: AISettingsView.size, style: [.titled, .closable])
    w.titleVisibility = .hidden
    w.titlebarAppearsTransparent = true
    w.contentView = hosting
    defer { w.close() }
    try await renderWindow(w, name: "ai-settings")
}

@MainActor
func renderWindow(_ w: Surface, name: String) async throws {
    if !w.isVisible {
        w.setFrameOrigin(NSScreen.atPointer.visibleFrame.origin)
        w.orderBack(nil)
        try await Task.sleep(for: .milliseconds(400))
    }
    let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
    guard
        let ownWindow = content.windows.first(where: {
            $0.windowID == CGWindowID(w.windowNumber)
                && $0.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier
        })
    else { throw CocoaError(.fileReadUnknown) }
    for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)] {
        w.appearance = NSAppearance(named: appearance)
        w.contentView?.layoutSubtreeIfNeeded()
        w.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(350))
        let shot = try await CaptureSource(window: ownWindow).capture()
        try shot.png().write(to: URL(fileURLWithPath: ".build/\(name)-\(mode).png"))
        print("预览已输出", name, mode)
    }
}
