import AppKit

@MainActor
func markEditingTests() throws {
    let sample = fixture(1440, 920)
    let domain = "local.qingjie.mark." + UUID().uuidString
    let defaults = UserDefaults(suiteName: domain)!
    defer { defaults.removePersistentDomain(forName: domain) }
    let window = Surface(title: "标注拖动自测", size: sample.size, style: [.borderless])
    defer { window.close() }
    var canvas = Canvas(sample, mode: .area, preferences: defaults)
    window.contentView = canvas

    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    func send(_ type: NSEvent.EventType, _ point: CGPoint, flags: NSEvent.ModifierFlags = []) {
        let event = NSEvent.mouseEvent(
            with: type, location: canvas.convert(point, to: nil), modifierFlags: flags, timestamp: 1,
            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        switch type {
        case .leftMouseDown: canvas.mouseDown(with: event)
        case .leftMouseUp: canvas.mouseUp(with: event)
        default: canvas.mouseDragged(with: event)
        }
    }
    func drag(_ a: CGPoint, _ b: CGPoint, flags: NSEvent.ModifierFlags = []) {
        send(.leftMouseDown, a, flags: flags)
        if a != b { send(.leftMouseDragged, b, flags: flags) }
        send(.leftMouseUp, b, flags: flags)
    }
    func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 1,
            windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
            isARepeat: false, keyCode: code)!
        canvas.keyDown(with: event)
    }
    drag(p(40, 50), p(650, 370))
    let art = canvas.art!
    let bar = canvas.subviews.compactMap { $0 as? CaptureBar }.first!
    let undo = bar.subviews.first { $0.toolTip == Command.undo.rawValue } as! ActionButton
    canvas.setTool(.box)
    canvas.boxRadius = 12
    drag(p(310, 200), p(110, 100))
    let original = art.marks[0]
    check(original.points == [p(270, 150), p(70, 50)] && original.radius == 12, "反向画框，坐标相对选区原点")
    let originalImage = try art.result()
    send(.leftMouseDown, p(160, 102))
    send(.leftMouseDragged, p(620, 340))
    send(.leftMouseDragged, p(180, 125))
    send(.leftMouseUp, p(190, 112))
    let moved = [p(300, 160), p(100, 60)]
    check(art.marks.count == 1 && art.selected?.points == moved, "拖红框边线移动，经过边界后回到鼠标位置")
    check(art.selected?.radius == 12 && bar.isHidden == false, "拖动保留圆角和工具栏")
    let after = try art.result()
    check(raw(after) != raw(originalImage), "导出采用移动后的坐标")
    canvas.run(.undo)
    let restored = try art.result()
    check(raw(restored) == raw(originalImage), "一次撤销完整拖动，保留原始红框")
    drag(p(155, 100), p(155, 100))
    check(art.canRedo, "只点击不消耗重做记录")
    canvas.run(.redo)
    check(art.marks[0].points == moved, "重做恢复移动")
    send(.leftMouseDown, p(190, 110))
    send(.leftMouseDragged, p(290, 130))
    key(53)
    send(.leftMouseUp, p(290, 130))
    check(art.marks[0].points == moved, "拖动过程中 Esc 放弃位移")
    drag(p(340, 210), p(360, 240))
    check(art.marks[0].points == [p(320, 190), p(100, 60)], "拖动角点缩放，另一角不动")
    drag(p(250, 110), p(295, 90))
    check(art.marks[0].points == [p(320, 190), p(100, 40)], "拖动上边中点只改变高度")
    canvas.run(.undo)
    canvas.run(.undo)
    key(124)
    key(125, .shift)
    check(art.selected?.points == [p(301, 170), p(101, 70)] && !art.canRedo, "方向键微调和 Shift 加速，新操作清空重做")
    key(51)
    check(art.marks.isEmpty && undo.isEnabled, "删除最后一个标注，工具栏仍可撤销")
    canvas.run(.undo)
    check(art.marks.count == 1 && art.selected?.tool == .box, "撤销删除恢复标注")
    canvas.setTool(.arrow)
    drag(p(180, 160), p(240, 160))
    check(art.marks.count == 2 && art.selected?.tool == .arrow, "矩形内部仍可画箭头")
    drag(p(210, 160), p(210, 180))
    check(art.selected?.points == [p(140, 130), p(200, 130)], "箭身拖动保持方向和长度")
    drag(p(240, 180), p(260, 205))
    check(art.selected?.points == [p(140, 130), p(220, 155)], "单独拖动箭头尖端")
    let top = art.marks[1]
    drag(p(175, 120), p(165, 115))
    check(art.selectedIndex == 0 && art.marks[1].points == top.points, "工具切换后拖动底层红框，不改变层级")
    key(117)
    check(art.marks.count == 1 && art.marks[0].tool == .arrow, "向前删除只移除选中的底层对象")
    canvas.run(.undo)
    check(art.marks.map(\.tool) == [.box, .arrow], "撤销删除保留原顺序")
    canvas.setTool(.select)
    drag(p(170, 145), p(180, 150))
    check(art.selected?.points == [p(301, 170), p(101, 70)], "指针工具可拖动矩形内部")
    canvas.setTool(.oval)
    drag(p(420, 110), p(540, 190))
    drag(p(516, 118), p(531, 133))
    check(art.selected?.points == [p(395, 75), p(515, 155)], "椭圆轮廓可直接拖动")
    drag(p(555, 165), p(560, 175))
    check(art.selected?.points == [p(395, 75), p(520, 155)], "椭圆右侧控制点可调宽")
    canvas.setTool(.pen)
    send(.leftMouseDown, p(100, 300))
    send(.leftMouseDragged, p(160, 260))
    send(.leftMouseUp, p(205, 300))
    drag(p(160, 260), p(165, 265))
    check(art.selected?.points == [p(65, 255), p(125, 215), p(170, 255)], "画笔按整条笔迹命中和移动")
    let count = art.marks.count
    drag(p(165, 265), p(165, 315), flags: .option)
    check(art.marks.count == count + 1, "按住 Option 从已有标注上起笔")
    drag(p(165, 265), p(180, 265))
    check(art.selectedIndex == count && art.marks[count - 1].points[1] == p(125, 215), "重叠笔迹优先移动最上层")
    canvas.setTool(.text)
    drag(p(380, 260), p(380, 260))
    let field = canvas.subviews.compactMap { $0 as? NSTextField }.first!
    field.stringValue = "拖动文字"
    canvas.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: field))
    drag(p(420, 270), p(430, 290))
    check(art.selected?.text == "拖动文字" && art.selected?.points == [p(350, 230)], "拖动已输入的文字，不再新建输入框")
    check(!canvas.subviews.contains { $0 is NSTextField }, "移动文字后无残留输入框")
    drag(p(410, 290), p(720, 460))
    let text = art.selected!
    let size = (text.text as NSString).size(withAttributes: [.font: text.font])
    check(
        text.points[0].x + size.width <= art.base.size.width
            && text.points[0].y + size.height <= art.base.size.height, "文字按字形大小限制边界")
    canvas.setTool(.mosaic)
    drag(p(370, 250), p(460, 320))
    drag(p(400, 280), p(500, 280))
    check(art.selected?.points == [p(430, 200), p(520, 270)], "马赛克拖动保持区域大小")
    let output = try art.result()
    let reference = Artwork(art.base)
    for m in art.marks.dropLast() { reference.add(m) }
    reference.add(Mark(tool: .mosaic, points: [p(430, 200), p(520, 270)], color: .red, width: 3))
    let expected = try reference.result()
    check(raw(output) == raw(expected), "马赛克在新区域重新采样，原位置无残影")
    drag(p(560, 320), p(530, 330))
    check(art.selected?.rect == CGRect(x: 430, y: 200, width: 60, height: 80), "马赛克可调整覆盖范围")
    let beforeClick = art.marks.count
    canvas.setTool(.select)
    drag(p(310, 335), p(310, 335))
    check(art.selected == nil && art.marks.count == beforeClick, "点空白取消标注选中")
    canvas = Canvas(sample, preferences: defaults)
    let scroll = NSScrollView(frame: CGRect(origin: .zero, size: sample.size))
    window.contentView = scroll
    scroll.documentView = canvas
    scroll.allowsMagnification = true
    scroll.magnification = 0.5
    canvas.setTool(.box)
    drag(p(60, 50), p(360, 260))
    drag(p(100, 57), p(120, 87))
    check(canvas.art?.selected?.points == [p(80, 80), p(380, 290)], "独立编辑器缩小到一半仍按屏幕容差移动")
    let edge = canvas.art!.selected!
    let limited = edge.dragged(by: p(-500, -500), handle: nil, within: sample.size)
    check(limited.rect.minX == edge.width / 2 && limited.rect.minY == edge.width / 2, "左上边缘保留完整线宽")
    let arrow = Mark(tool: .arrow, points: [p(10, 20), p(130, 20)], color: .red, width: 5)
    check(arrow.hit(p(108, 31), tolerance: 2, includeInterior: false), "箭翼也能拾取")
    check(!original.hit(p(70, 50), tolerance: 1, includeInterior: false), "圆角外的空白不拦截绘制")
    canvas.boxRadius = 28
    canvas.run(.undo)
    check(
        canvas.art?.selected?.radius == 28 && canvas.art?.selected?.points.first == p(60, 50),
        "撤销位移不覆盖随后调整的圆角")
    canvas.setTool(.pen)
    drag(p(150, 350), p(150, 350))
    drag(p(150, 350), p(165, 365))
    check(canvas.art?.selected?.points == [p(165, 365)], "单击画出的笔点也能拖动")
    canvas.setTool(.arrow)
    drag(p(280, 390), p(290, 390))
    drag(p(285, 390), p(315, 380))
    check(canvas.art?.selected?.points == [p(310, 380), p(320, 380)], "短箭头优先保留整体拖动")
}
