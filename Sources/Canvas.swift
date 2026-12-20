import AppKit

struct WindowHit {
    let id: CGWindowID
    let rect: CGRect
}

final class Canvas: NSView, NSTextFieldDelegate {
    private let source: Shot
    private let background: NSImage
    private let mode: CaptureMode?
    private let hits: [WindowHit]
    private var hovered: WindowHit?
    private var hint: CaptureHint?
    private var selection: CGRect? { didSet { updateHint() } }
    private(set) var art: Artwork?
    private var captureBar: CaptureBar?
    private weak var editorBar: Toolbox?
    private(set) var tool: Tool = .select
    var ink = NSColor.systemRed
    var thickness: CGFloat = 3
    private let preferences: UserDefaults
    var radius: CGFloat {
        didSet {
            preferences.set(Double(radius), forKey: "shotRadius")
            needsDisplay = true
        }
    }
    var boxRadius: CGFloat {
        didSet {
            preferences.set(Double(boxRadius), forKey: "boxRadius")
            art?.roundSelectedBox(boxRadius)
            needsDisplay = true
        }
    }
    var displayedBoxRadius: CGFloat {
        if let mark = art?.selected, mark.tool == .box { return mark.radius }
        return boxRadius
    }
    var onCommand: ((Command, Shot, CGRect) -> Void)?
    var onPick: ((CGWindowID) -> Void)?
    var onStart: (() -> Void)?
    private var field: NSTextField?
    private var draft: Mark?
    private var down = CGPoint.zero
    private enum Drag {
        case newBox
        case move(CGRect)
        case resize(CGPoint)
        case draw
        case edit(MarkHandle?)
    }
    private var drag: Drag?
    private var tracking: NSTrackingArea?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    init(_ shot: Shot, mode: CaptureMode? = nil, hits: [WindowHit] = [], preferences: UserDefaults = .standard)
    {
        self.preferences = preferences
        let adjustable = mode == .area || mode == .long
        radius = adjustable || mode == nil ? CGFloat(preferences.double(forKey: "shotRadius")) : 0
        boxRadius = CGFloat(preferences.double(forKey: "boxRadius"))
        source = shot
        background = shot.picture
        self.mode = mode
        self.hits = hits
        super.init(frame: CGRect(origin: .zero, size: shot.size))
        if mode == nil {
            selection = bounds
            art = Artwork(shot)
            tool = .arrow
        }
        if mode != nil {
            let badge = CaptureHint(canvas: adjustable ? self : nil)
            hint = badge
            addSubview(badge)
            updateHint()
            let bar = CaptureBar(canvas: self)
            captureBar = bar
            addSubview(bar)
            addSubview(bar.styles)
            badge.onChange = { [weak self] in self?.needsDisplay = true }
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero, options: [.inVisibleRect, .activeAlways, .mouseMoved, .mouseEnteredAndExited],
            owner: self)
        addTrackingArea(area)
        tracking = area
    }
    private func refreshTools() {
        captureBar?.refresh()
        editorBar?.refresh()
    }
    func setTool(_ value: Tool) {
        endTyping()
        art?.select(nil)
        tool = value
        needsDisplay = true
        refreshTools()
        window?.makeFirstResponder(self)
    }
    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        if mode == nil && radius > 0 {
            NSColor(white: 0.5, alpha: 1).setFill()
            bounds.fill()
            bounds.outline(radius: radius).addClip()
        }
        background.draw(
            in: bounds, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
        if let selection, let art {
            if mode != nil { selection.outline(radius: radius).addClip() }
            NSGraphicsContext.current?.cgContext.translateBy(x: selection.minX, y: selection.minY)
            if let selected = art.selected {
                art.drawMarks(preview: draft)
                (draft ?? selected).drawSelection(unit: unit)
            } else {
                art.drawMarks()
                if field == nil { draft?.draw(on: art.base) }
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        guard mode != nil else { return }
        let rect = selection ?? hovered?.rect ?? .zero
        let border = rect.outline(radius: selection == nil ? 0 : radius)
        let mask = NSBezierPath(rect: bounds)
        mask.windingRule = .evenOdd
        if !rect.isEmpty { mask.append(border) }
        NSColor.black.withAlphaComponent(hint?.shade ?? 0.47).setFill()
        mask.fill()
        guard !rect.isEmpty else { return }
        border.lineWidth = 1 / source.scale
        NSColor.white.withAlphaComponent(0.76).setStroke()
        border.stroke()
        // 直角贴着边界外侧，避免遮住用户框选的边缘像素。
        let length = min(18, min(rect.width, rect.height) / 2)
        let brackets = NSBezierPath()
        brackets.lineWidth = 4
        for corner in corners(rect) {
            let dx: CGFloat = corner.x == rect.minX ? 1 : -1
            let dy: CGFloat = corner.y == rect.minY ? 1 : -1
            let x = min(max(2, corner.x - dx * 1.5), bounds.maxX - 2)
            let y = min(max(2, corner.y - dy * 1.5), bounds.maxY - 2)
            brackets.move(to: CGPoint(x: x + dx * length, y: y))
            brackets.line(to: CGPoint(x: x, y: y))
            brackets.line(to: CGPoint(x: x, y: y + dy * length))
        }
        CaptureBar.blue.setStroke()
        brackets.stroke()
    }
    private func updateHint() {
        guard let mode, let hint else { return }
        var text = mode.hint + "    ·    Esc 取消"
        if let selection {
            let size = source.pixels(selection)
            text = "\(Int(size.width)) × \(Int(size.height))"
        }
        hint.update(text: text, selection: selection, area: bounds)
    }
    private func corners(_ r: CGRect) -> [CGPoint] {
        [r.origin, CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)]
    }
    private var canAdjust: Bool { mode != nil && tool == .select && art?.marks.isEmpty == true }
    // 控制点和鼠标容差按屏幕上的点数计算，独立编辑器可缩放。
    private var unit: CGFloat { 1 / (enclosingScrollView?.magnification ?? 1) }
    private func markTarget(at p: CGPoint, flags: NSEvent.ModifierFlags) -> (index: Int, handle: MarkHandle?)? {
        guard let art, let selection, selection.contains(p),
            tool == .select || !flags.contains(.option)
        else { return nil }
        let point = p.relative(to: selection.origin)
        let scale = unit
        if let i = art.selectedIndex,
            let handle = art.marks[i].handles(unit: scale).first(where: {
                hypot($0.point.x - point.x, $0.point.y - point.y) <= 5 * scale
            })
        {
            return (i, handle)
        }
        // 从最上层开始命中。绘图时保留空心图形内部，方便继续添加标注。
        if let i = art.marks.lastIndex(where: {
            $0.hit(point, tolerance: 4 * scale, includeInterior: tool == .select)
        }) {
            return (i, nil)
        }
        return nil
    }
    private func location(_ event: NSEvent) -> CGPoint {
        convert(event.locationInWindow, from: nil).limited(to: bounds)
    }
    func hover(_ p: CGPoint) {
        guard selection == nil else { return }
        hovered = hits.first { $0.rect.contains(p) }
        needsDisplay = true
    }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseMoved(with event: NSEvent) {
        let p = location(event)
        hover(p)
        if let bar = captureBar,
            (!bar.isHidden && bar.frame.contains(p)) || (!bar.styles.isHidden && bar.styles.frame.contains(p))
                || hint?.frame.contains(p) == true
        {
            NSCursor.arrow.set()
        } else if let target = markTarget(at: p, flags: event.modifierFlags) {
            (target.handle?.cursor ?? .openHand).set()
        } else if canAdjust && selection?.contains(p) == true {
            NSCursor.openHand.set()
        } else if tool == .text {
            NSCursor.iBeam.set()
        } else {
            NSCursor.crosshair.set()
        }
    }

    override func mouseDown(with event: NSEvent) {
        endTyping()
        window?.makeKey()
        window?.makeFirstResponder(self)
        down = location(event)
        if mode == .window {
            hover(down)
            if let hovered { onPick?(hovered.id) } else { NSSound.beep() }
            return
        }
        if let rect = selection {
            if let target = markTarget(at: down, flags: event.modifierFlags) {
                art?.select(target.index)
                drag = .edit(target.handle)
                (target.handle?.cursor ?? .closedHand).set()
                needsDisplay = true
                refreshTools()
                return
            }
            art?.select(nil)
            needsDisplay = true
            refreshTools()
            if event.clickCount >= 2 && tool == .select && rect.contains(down) {
                run(.copy)
                return
            }
            if tool != .select {
                guard rect.contains(down) else { return }
                let point = down.relative(to: rect.origin)
                draft = Mark(tool: tool, points: [point], color: ink, width: thickness, radius: boxRadius)
                if tool == .text { startTyping(at: down, within: rect) } else { drag = .draw }
                return
            }
            guard canAdjust else { return }
            if let i = corners(rect).firstIndex(where: { hypot($0.x - down.x, $0.y - down.y) < 9 }) {
                drag = .resize(corners(rect)[3 - i])
            } else if rect.contains(down) {
                drag = .move(rect)
            } else {
                drag = .newBox
            }
        } else {
            onStart?()
            hover(down)
            drag = .newBox
        }
        captureBar?.hide()
    }
    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        let p = location(event)
        switch drag {
        case .newBox: selection = CGRect(between: down, and: p).integral
        case .move(let rect):
            let x = min(max(0, rect.minX + p.x - down.x), bounds.width - rect.width)
            let y = min(max(0, rect.minY + p.y - down.y), bounds.height - rect.height)
            selection = CGRect(origin: CGPoint(x: x.rounded(), y: y.rounded()), size: rect.size)
        case .resize(let anchor): selection = CGRect(between: anchor, and: p).integral
        case .edit(let handle):
            guard let art, let selected = art.selected else { return }
            draft = selected.dragged(by: p.relative(to: down), handle: handle, within: art.base.size)
        case .draw:
            guard let selection else { return }
            let point = p.limited(to: selection).relative(to: selection.origin)
            if tool == .pen && draft?.points.last == point { return }
            if tool == .pen || draft?.points.count == 1 {
                draft?.points.append(point)
            } else {
                draft?.points[1] = point
            }
        }
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        guard let drag else { return }
        defer {
            self.drag = nil
            needsDisplay = true
            refreshTools()
        }
        if case .edit = drag {
            mouseDragged(with: event)
            finishEdit(commit: true)
            mouseMoved(with: event)
            return
        }
        if case .draw = drag {
            mouseDragged(with: event)
            if let mark = draft {
                switch mark.tool {
                case .pen: art?.add(mark)
                case .arrow: if mark.points.first != mark.points.last { art?.add(mark) }
                default: if !mark.rect.isEmpty { art?.add(mark) }
                }
            }
            draft = nil
            return
        }
        let p = location(event)
        if case .newBox = drag, hypot(p.x - down.x, p.y - down.y) < 3 {
            selection = hits.first(where: { $0.rect.contains(down) })?.rect
        } else {
            mouseDragged(with: event)
        }
        guard let rect = selection?.integral.intersection(bounds), rect.width >= 2, rect.height >= 2,
            let part = source.crop(rect)
        else {
            selection = nil
            art = nil
            return
        }
        selection = rect
        art = Artwork(part)
        switch mode {
        case .long: run(.scroll)
        case .ocr: run(.recognize)
        case .translate: run(.translate)
        default: captureBar?.place(near: rect, in: bounds)
        }
    }
    private func startTyping(at p: CGPoint, within rect: CGRect) {
        guard let mark = draft else { return }
        let input = NSTextField(
            frame: CGRect(
                x: p.x, y: p.y, width: max(80, rect.maxX - p.x), height: ceil(mark.font.pointSize * 1.6)))
        input.font = mark.font
        input.textColor = mark.color
        input.backgroundColor = NSColor.windowBackgroundColor.withAlphaComponent(0.65)
        input.isBordered = false
        input.usesSingleLineMode = true
        input.delegate = self
        input.focusRingType = .none
        addSubview(input)
        field = input
        window?.makeFirstResponder(input)
    }
    func controlTextDidEndEditing(_ obj: Notification) {
        let code = obj.userInfo?["NSTextMovement"] as? Int
        endTyping(cancel: code == NSTextMovement.cancel.rawValue)
    }
    private func endTyping(cancel: Bool = false) {
        guard let field else { return }
        self.field = nil
        field.delegate = nil
        if !cancel, var mark = draft, !field.stringValue.isEmpty {
            mark.text = field.stringValue
            art?.add(mark)
        }
        draft = nil
        field.removeFromSuperview()
        window?.makeFirstResponder(self)
        refreshTools()
        needsDisplay = true
    }
    override func rightMouseDown(with event: NSEvent) { run(.cancel) }
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53:
            if case .edit = drag { finishEdit(commit: false) } else { run(.cancel) }
        case 36, 76: run(.copy)
        case 51, 117, 123...126:
            guard field == nil, drag == nil, let art, let selected = art.selected else { return }
            let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
            if event.keyCode == 51 || event.keyCode == 117 {
                art.deleteSelected()
            } else {
                let delta: CGPoint
                switch event.keyCode {
                case 123: delta = CGPoint(x: -step, y: 0)
                case 124: delta = CGPoint(x: step, y: 0)
                case 125: delta = CGPoint(x: 0, y: step)
                default: delta = CGPoint(x: 0, y: -step)
                }
                art.reposition(selected.dragged(by: delta, handle: nil, within: art.base.size))
            }
            refreshTools()
            needsDisplay = true
        default: super.keyDown(with: event)
        }
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard field == nil, event.modifierFlags.contains(.command) else {
            return super.performKeyEquivalent(with: event)
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "z": run(event.modifierFlags.contains(.shift) ? .redo : .undo)
        case "s": run(.save)
        case "c": run(.copy)
        case "l" where mode != nil: run(.scroll)
        case "o": run(.recognize)
        case "t": run(.translate)
        case "p": run(.pin)
        case "w": run(.cancel)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
    private func finishEdit(commit: Bool) {
        if commit, let draft { art?.reposition(draft) }
        draft = nil
        drag = nil
        needsDisplay = true
        NSCursor.arrow.set()
    }
    func run(_ command: Command) {
        endTyping()
        if case .edit = drag {
            if command == .undo || command == .redo {
                finishEdit(commit: false)
                return
            }
            finishEdit(commit: command != .cancel)
        }
        if command == .cancel {
            onCommand?(.cancel, source, .zero)
            return
        }
        guard let art, let selection else { return }
        if command == .undo || command == .redo {
            if command == .undo { art.undo() } else { art.redo() }
            refreshTools()
            needsDisplay = true
            return
        }
        if command == .scroll && !art.marks.isEmpty {
            NSSound.beep()
            return
        }
        // 长截图保留矩形帧，拼接完成后统一裁角。识字不丢弃角落里的字符。
        let outputRadius: CGFloat = [.copy, .save, .pin].contains(command) ? radius : 0
        do { onCommand?(command, try art.result(radius: outputRadius), selection) } catch {
            NSApp.presentError(error)
        }
    }

    static func edit(_ shot: Shot) {
        let v = Canvas(shot)
        let screen = NSScreen.atPointer.visibleFrame
        let w = min(screen.width - 32, max(710, shot.size.width + 36))
        let h = min(screen.height - 80, max(300, shot.size.height + 94))
        let win = Surface(title: "轻截   ·   \(shot.dimensions) 像素", size: CGSize(width: w, height: h))
        win.acceptsMouseMovedEvents = true
        let container = win.contentView!
        let scroll = NSScrollView(frame: CGRect(x: 0, y: 64, width: w, height: h - 64))
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autoresizingMask = [.width, .height]
        scroll.documentView = v
        scroll.allowsMagnification = true
        scroll.minMagnification = min(0.05, (w - 16) / shot.size.width)
        scroll.maxMagnification = 5
        container.addSubview(scroll)
        scroll.magnification = min(1, (w - 16) / shot.size.width)
        v.scroll(.zero)
        let tools = Toolbox(canvas: v)
        v.editorBar = tools
        tools.setFrameOrigin(CGPoint(x: (w - tools.frame.width) / 2, y: 8))
        tools.autoresizingMask = [.minXMargin, .maxXMargin]
        container.addSubview(tools)
        win.contentMinSize = CGSize(width: tools.frame.width + 24, height: 215)
        v.onCommand = { [weak win] command, result, _ in
            dispatchResult(command, result) { win?.close() }
        }
        win.center()
        win.show()
        win.makeFirstResponder(v)
    }
}

@MainActor
func dispatchResult(_ command: Command, _ shot: Shot, close: () -> Void) {
    switch command {
    case .copy:
        shot.copy()
        close()
    case .save: if shot.save() { close() }
    case .pin:
        close()
        PinView.show(shot)
    case .recognize, .translate:
        close()
        TextPanel.show(shot, translate: command == .translate)
    case .cancel: close()
    default: break
    }
}
