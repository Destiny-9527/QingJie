import AppKit

enum Command: String {
    case undo = "撤销 ⌘Z"
    case redo = "重做 ⇧⌘Z"
    case scroll = "滚动长截图 ⌘L"
    case recognize = "提取文字 ⌘O"
    case translate = "AI 翻译 ⌘T"
    case pin = "贴图置顶 ⌘P"
    case save = "保存 ⌘S"
    case cancel = "取消 Esc"
    case copy = "复制 ↩"
}

enum StrokeOptions {
    static let names = ["红色", "橙色", "黄色", "绿色", "青色", "蓝色", "紫色", "黑色", "白色"]
    static let colors: [NSColor] = [
        .systemRed, .systemOrange, .systemYellow, .systemGreen, .systemTeal, .systemBlue, .systemPurple, .black,
        .white,
    ]
    static let widths: [CGFloat] = [1.5, 3, 5, 8]
}

final class Toolbox: NSView {
    private weak var canvas: Canvas?
    private var toggles: [Tool: ActionButton] = [:]
    private var buttons: [Command: ActionButton] = [:]
    private var colorButton: ActionButton!
    private lazy var cornerButton = ActionButton("圆角") { [weak self] in self?.showCorners() }
    private let cornerPanel = NSPopover()
    private var group = NSView()
    private var x: CGFloat = 8

    init(canvas: Canvas) {
        self.canvas = canvas
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: 48))
        for tool in Tool.allCases where tool != .select {
            toggles[tool] = button(tool.symbol, tool.rawValue) { [weak canvas] in
                canvas?.setTool(canvas?.tool == tool ? .select : tool)
            }
        }
        colorButton = button("circle.fill", "标注颜色") { [weak self] in self?.styleMenu(color: true) }
        _ = button("line.3.horizontal.decrease", "粗细和字号") { [weak self] in self?.styleMenu(color: false) }
        cornerButton.frame = CGRect(x: x, y: 8, width: 47, height: 32)
        cornerButton.bezelStyle = .accessoryBarAction
        cornerButton.showsBorderOnlyWhileMouseInside = true
        cornerButton.toolTip = "调整截图和矩形标注的圆角"
        group.addSubview(cornerButton)
        x += 48
        let drawing = finishGroup(at: 0)
        add(.undo, "arrow.uturn.backward")
        add(.redo, "arrow.uturn.forward")
        divider()
        add(.recognize, "text.viewfinder")
        add(.translate, "translate")
        add(.pin, "pin")
        add(.save, "square.and.arrow.down")
        divider()
        add(.cancel, "xmark")
        let actions = finishGroup(at: drawing.frame.maxX + 8)
        let copy = ActionButton("复制", image: "checkmark") { [weak canvas] in canvas?.run(.copy) }
        copy.toolTip = Command.copy.rawValue
        copy.frame = CGRect(x: actions.frame.maxX + 8, y: 3, width: 76, height: 42)
        buttons[.copy] = copy
        setFrameSize(CGSize(width: copy.frame.maxX, height: 48))

        let row = NSView(frame: bounds)
        row.addSubview(drawing)
        row.addSubview(actions)
        if #available(macOS 26.0, *) {
            let accent = NSGlassEffectView(frame: copy.frame)
            accent.style = .regular
            accent.cornerRadius = copy.frame.height / 2
            accent.tintColor = NSColor(srgbRed: 0.02, green: 0.39, blue: 0.84, alpha: 1)
            copy.frame = accent.bounds
            copy.isBordered = false
            copy.imageHugsTitle = true
            copy.attributedTitle = NSAttributedString(
                string: "复制",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.white,
                ])
            copy.image = iconImage("checkmark", color: .white)
            accent.contentView = copy
            row.addSubview(accent)
            let glass = NSGlassEffectContainerView(frame: bounds)
            glass.spacing = 0
            glass.contentView = row
            addSubview(glass)
        } else {
            copy.useGlass(primary: true)
            row.addSubview(copy)
            addSubview(row)
        }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func finishGroup(at start: CGFloat) -> NSView {
        group.frame = CGRect(x: start, y: 0, width: x + 7, height: 48)
        let surface = glassSurface(group, radius: 24)
        group = NSView()
        x = 8
        return surface
    }
    private func divider() {
        let line = NSBox(frame: CGRect(x: x + 4, y: 14, width: 1, height: 20))
        line.boxType = .separator
        group.addSubview(line)
        x += 9
    }
    // 明确给符号着色，副屏浮层未激活时仍能分清可用操作与禁用操作。
    private func iconImage(_ name: String, color: NSColor) -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
            .applying(.init(paletteColors: [color]))
        let source = symbol(name, name)
        let image = source.withSymbolConfiguration(config) ?? source
        image.isTemplate = false
        return image
    }

    private func button(_ icon: String, _ title: String, action: @escaping () -> Void) -> ActionButton {
        let b = ActionButton("", image: icon, action: action)
        b.toolTip = title
        b.setAccessibilityLabel(title)
        b.bezelStyle = .accessoryBarAction
        b.showsBorderOnlyWhileMouseInside = true
        b.wantsLayer = true
        b.layer?.cornerRadius = 16
        b.image = iconImage(icon, color: .labelColor)
        b.frame = CGRect(x: x, y: 8, width: 32, height: 32)
        group.addSubview(b)
        x += 33
        return b
    }
    private func add(_ command: Command, _ icon: String) {
        buttons[command] = button(icon, command.rawValue) { [weak canvas] in
            canvas?.run(command)
        }
    }

    private func showCorners() {
        guard let canvas else { return }
        if cornerPanel.isShown {
            cornerPanel.close()
            return
        }
        let controller = NSViewController()
        controller.view = Self.cornerControls(for: canvas)
        cornerPanel.contentViewController = controller
        cornerPanel.behavior = .transient
        cornerPanel.show(relativeTo: cornerButton.bounds, of: cornerButton, preferredEdge: .maxY)
    }

    static func cornerControls(for canvas: Canvas) -> NSView {
        let view = NSView(frame: CGRect(x: 0, y: 0, width: 292, height: 92))
        let shot = RadiusControl("截图圆角", radius: canvas.radius) { [weak canvas] in canvas?.radius = $0 }
        let box = RadiusControl("矩形圆角", radius: canvas.displayedBoxRadius) { [weak canvas] in
            canvas?.boxRadius = $0
        }
        shot.setFrameOrigin(CGPoint(x: 16, y: 50))
        box.setFrameOrigin(CGPoint(x: 16, y: 14))
        view.addSubview(shot)
        view.addSubview(box)
        return view
    }

    private func styleMenu(color: Bool) {
        guard let canvas else { return }
        let menu = NSMenu()
        let names = StrokeOptions.names
        let labels = color ? names : ["细 · 16 号", "常规 · 20 号", "粗 · 26 号", "特粗 · 35 号"]
        for (index, label) in labels.enumerated() {
            let option = menu.addItem(withTitle: label, action: #selector(choose(_:)), keyEquivalent: "")
            option.target = self
            option.tag = index + (color ? 0 : 100)
            if color {
                let config = NSImage.SymbolConfiguration(paletteColors: [StrokeOptions.colors[index]])
                option.image = symbol("circle.fill", label).withSymbolConfiguration(config)
                option.state = StrokeOptions.colors[index] == canvas.ink ? .on : .off
            } else {
                option.state = StrokeOptions.widths[index] == canvas.thickness ? .on : .off
            }
        }
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: -5), in: colorButton)
    }
    @objc private func choose(_ item: NSMenuItem) {
        if item.tag < 100 {
            canvas?.ink = StrokeOptions.colors[item.tag]
        } else {
            canvas?.thickness = StrokeOptions.widths[item.tag - 100]
        }
        refresh()
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if colorButton != nil { refresh() }
    }
    func refresh() {
        guard let canvas else { return }
        for (tool, b) in toggles {
            let selected = tool == canvas.tool
            b.layer?.backgroundColor =
                selected ? NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor : nil
            b.image = iconImage(tool.symbol, color: selected ? .controlAccentColor : .labelColor)
        }
        let ink = canvas.ink
        colorButton.image = NSImage(size: CGSize(width: 18, height: 18), flipped: false) { rect in
            let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
            ink.setFill()
            circle.fill()
            NSColor.labelColor.withAlphaComponent(0.32).setStroke()
            circle.stroke()
            return true
        }
        buttons[.undo]?.isEnabled = canvas.art?.canUndo == true
        buttons[.redo]?.isEnabled = canvas.art?.canRedo == true
    }
}
