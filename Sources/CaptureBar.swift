import AppKit

// 只有屏幕上的框选浮层使用这一组控件，独立编辑窗口沿用系统材质。
final class CaptureBar: NSView {
    static let blue = NSColor(srgbRed: 0.15, green: 0.68, blue: 1, alpha: 1)
    let styles = NSView()
    private weak var canvas: Canvas?
    private var tools: [Tool: ActionButton] = [:]
    private var commands: [Command: ActionButton] = [:]
    private var swatches: [ActionButton] = []
    private var weights: [ActionButton] = []
    private let boxCorners: RadiusControl
    private var aboveSelection = false

    init(canvas: Canvas) {
        self.canvas = canvas
        boxCorners = RadiusControl("矩形圆角", radius: canvas.boxRadius, compact: true) { [weak canvas] in
            canvas?.boxRadius = $0
        }
        super.init(frame: .zero)
        stylePanel(self)
        stylePanel(styles)
        isHidden = true
        styles.isHidden = true
        var x: CGFloat = 6
        func append(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> ActionButton {
            let button = makeButton(label, image: Self.icon(icon), action: action)
            button.frame = CGRect(x: x + 1, y: 5, width: 30, height: 30)
            addSubview(button)
            x += 32
            return button
        }
        for tool in [Tool.box, .oval, .arrow, .pen, .mosaic, .text, .select] {
            tools[tool] = append(tool.symbol, tool.rawValue) { [weak canvas] in
                canvas?.setTool(canvas?.tool == tool ? .select : tool)
            }
        }
        let actions: [(Command, String)] = [
            (.pin, "pin.fill"), (.undo, "arrow.uturn.backward"), (.redo, "arrow.uturn.forward"),
            (.recognize, "ocr"), (.translate, "translate"), (.cancel, "xmark"),
            (.scroll, "scroll"), (.save, "save"), (.copy, "checkmark"),
        ]
        for (command, icon) in actions {
            commands[command] = append(icon, command.rawValue) { [weak canvas] in canvas?.run(command) }
        }
        setFrameSize(CGSize(width: x + 6, height: 40))
        makeStyles()
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func stylePanel(_ view: NSView) {
        view.appearance = NSAppearance(named: .aqua)
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.white.cgColor
        view.layer?.cornerRadius = 5
        view.layer?.shadowColor = NSColor.black.cgColor
        view.layer?.shadowOpacity = 0.22
        view.layer?.shadowRadius = 5
        view.layer?.shadowOffset = CGSize(width: 0, height: -1)
        view.layer?.masksToBounds = false
    }

    private func makeButton(_ label: String, image: NSImage, action: @escaping () -> Void) -> ActionButton {
        let b = ActionButton("", action: action)
        b.image = image
        b.imagePosition = .imageOnly
        b.toolTip = label
        b.setAccessibilityLabel(label)
        b.isBordered = false
        b.wantsLayer = true
        b.layer?.cornerRadius = 4
        return b
    }

    private func makeStyles() {
        var x: CGFloat = 6
        func option(_ label: String, color: NSColor, diameter: CGFloat, action: @escaping () -> Void)
            -> ActionButton
        {
            let image = NSImage(size: CGSize(width: 18, height: 18), flipped: false) { rect in
                let inset = (rect.width - diameter) / 2
                let path = NSBezierPath(ovalIn: rect.insetBy(dx: inset, dy: inset))
                color.setFill()
                path.fill()
                NSColor.black.withAlphaComponent(0.18).setStroke()
                path.stroke()
                return true
            }
            let b = makeButton(label, image: image, action: action)
            b.frame = CGRect(x: x, y: 5, width: 22, height: 22)
            styles.addSubview(b)
            x += 25
            return b
        }
        for width in StrokeOptions.widths {
            weights.append(
                option("粗细 \(width)", color: .black, diameter: width + 2) { [weak self] in
                    self?.canvas?.thickness = width
                    self?.refresh()
                })
        }
        x += 6
        for (index, color) in StrokeOptions.colors.enumerated() {
            swatches.append(
                option(StrokeOptions.names[index], color: color, diameter: 14) { [weak self] in
                    self?.canvas?.ink = color
                    self?.refresh()
                })
        }
        boxCorners.setFrameOrigin(CGPoint(x: x + 7, y: 6))
        styles.addSubview(boxCorners)
        styles.setFrameSize(CGSize(width: x + 3, height: 32))
    }

    func place(near rect: CGRect, in area: CGRect) {
        let width = bounds.width
        let height = bounds.height
        let ideal = rect.width < width ? rect.midX - width / 2 : rect.maxX - width
        let x = max(6, min(area.width - width - 6, ideal))
        var y = rect.maxY + 10
        aboveSelection = y + height > area.height - 6
        if aboveSelection {
            // 尺寸条位于上沿，工具栏反向展开时让开它。
            let top = rect.minY - height - 34
            y = top >= 6 ? top : area.height - height - 10
        }
        setFrameOrigin(CGPoint(x: x.rounded(), y: y.rounded()))
        isHidden = false
        refresh()
    }
    func hide() {
        isHidden = true
        styles.isHidden = true
    }

    func refresh() {
        guard let canvas else { return }
        for (tool, button) in tools {
            let selected = tool == canvas.tool && (tool != .select || canvas.art?.marks.isEmpty == false)
            button.layer?.backgroundColor = selected ? Self.blue.withAlphaComponent(0.18).cgColor : nil
            button.setAccessibilityValue(selected ? 1 : 0)
        }
        commands[.undo]?.isEnabled = canvas.art?.canUndo == true
        commands[.redo]?.isEnabled = canvas.art?.canRedo == true
        commands[.scroll]?.isEnabled = canvas.art?.marks.isEmpty != false
        styles.isHidden = isHidden || canvas.tool == .select
        guard !styles.isHidden else { return }
        boxCorners.isHidden = canvas.tool != .box
        boxCorners.display(canvas.displayedBoxRadius)
        let width = boxCorners.isHidden ? boxCorners.frame.minX - 4 : boxCorners.frame.maxX + 9
        styles.setFrameSize(CGSize(width: width, height: 32))
        let below = frame.maxY + 5
        let above = frame.minY - styles.frame.height - 5
        let preferAbove = aboveSelection || below + styles.frame.height > canvas.bounds.height - 5
        let y = preferAbove && above >= 5 ? above : below
        styles.setFrameOrigin(CGPoint(x: frame.minX, y: y))
        for (i, b) in swatches.enumerated() {
            b.layer?.borderColor = Self.blue.cgColor
            b.layer?.borderWidth = canvas.ink == StrokeOptions.colors[i] ? 1.5 : 0
        }
        for (i, b) in weights.enumerated() {
            b.layer?.backgroundColor =
                canvas.thickness == StrokeOptions.widths[i] ? Self.blue.withAlphaComponent(0.18).cgColor : nil
        }
    }

    // 在统一的 20 点画布内绘制细线图标，和最终导出的标注分离。
    private static func icon(_ name: String) -> NSImage {
        NSImage(size: CGSize(width: 20, height: 20), flipped: true) { _ in
            let black = NSColor(white: 0.07, alpha: 1)
            black.set()
            func line(_ points: [(CGFloat, CGFloat)], fill: Bool = false) {
                let path = NSBezierPath()
                path.lineWidth = 1.15
                path.lineJoinStyle = .round
                path.lineCapStyle = .round
                path.move(to: CGPoint(x: points[0].0, y: points[0].1))
                for (x, y) in points.dropFirst() { path.line(to: CGPoint(x: x, y: y)) }
                if fill {
                    path.close()
                    path.fill()
                } else {
                    path.stroke()
                }
            }
            let box = CGRect(x: 3.5, y: 3.5, width: 13, height: 13)
            switch name {
            case "rectangle": NSBezierPath(rect: box).stroke()
            case "oval": NSBezierPath(ovalIn: box).stroke()
            case "arrow.up.right":
                line([(3, 17), (13, 7)])
                line([(8, 5), (17, 3), (15, 12)], fill: true)
            case "pencil.tip":
                line([(3, 13), (13, 3), (17, 7), (7, 17), (3, 17), (3, 13)])
                line([(11, 5), (15, 9)])
            case "squareshape.split.3x3":
                NSBezierPath(rect: box).stroke()
                for i in [3.5, 10.0] { NSBezierPath(rect: CGRect(x: i, y: i, width: 6.5, height: 6.5)).fill() }
            case "textformat":
                line([(3.5, 17), (10, 3), (16.5, 17)])
                line([(6.5, 11), (13.5, 11)])
            case "ocr":
                NSBezierPath(roundedRect: CGRect(x: 0, y: 3, width: 20, height: 14), xRadius: 2, yRadius: 2)
                    .fill()
                let attr: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: 7.5, weight: .bold), .foregroundColor: NSColor.white,
                ]
                let text = "OCR" as NSString
                let size = text.size(withAttributes: attr)
                text.draw(
                    at: CGPoint(x: (20 - size.width) / 2, y: (20 - size.height) / 2), withAttributes: attr)
            case "scroll":
                NSBezierPath(roundedRect: CGRect(x: 6, y: 5, width: 8, height: 10), xRadius: 2, yRadius: 2)
                    .stroke()
                line([(6, 8), (14, 8)])
                line([(8, 3), (10, 1), (12, 3)])
                line([(8, 17), (10, 19), (12, 17)])
            case "save":
                line([(10, 2), (10, 13)])
                line([(6.5, 10), (10, 13.5), (13.5, 10)])
                line([(3, 14), (3, 17), (17, 17), (17, 14)])
            case "xmark":
                line([(4, 4), (16, 16)])
                line([(16, 4), (4, 16)])
            case "checkmark": line([(3, 10), (9, 16), (17, 4)])
            case "pin.fill":
                line([(3, 17), (9, 11)])
                line([(5, 9), (9, 8), (13, 4), (13, 2), (18, 7), (16, 7), (12, 11), (11, 15)], fill: true)
            default:
                let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .light)
                    .applying(.init(paletteColors: [black]))
                let image = symbol(name, name).withSymbolConfiguration(config)
                image?.draw(
                    in: CGRect(x: 2, y: 2, width: 16, height: 16), from: .zero, operation: .sourceOver,
                    fraction: 1, respectFlipped: true, hints: nil)
            }
            return true
        }
    }
}

// 尺寸条上的遮罩只影响取景，截图圆角同时影响预览和导出。
final class CaptureHint: NSView {
    private let label = NSTextField(labelWithString: "")
    private let slider = NSSlider()
    private var corners: RadiusControl?
    private let sun = NSImageView()
    var onChange: (() -> Void)?
    var shade: CGFloat { CGFloat(slider.doubleValue) }

    init(canvas: Canvas?) {
        super.init(frame: CGRect(x: 0, y: 0, width: 185, height: 20))
        wantsLayer = true
        layer?.cornerRadius = 4
        label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        label.textColor = .white
        addSubview(label)
        slider.cell = ShadeCell()
        slider.minValue = 0.47
        slider.maxValue = 0.90
        slider.doubleValue = slider.minValue
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(changed)
        slider.toolTip = "调整选区外的明暗"
        slider.setAccessibilityLabel("选区外的遮罩深度")
        addSubview(slider)
        sun.image = NSImage(systemSymbolName: "sun.max.fill", accessibilityDescription: "遮罩深度")
        sun.contentTintColor = .white
        addSubview(sun)
        if let canvas {
            let control = RadiusControl("截图圆角", radius: canvas.radius, compact: true, onBlue: true) {
                [weak canvas] in canvas?.radius = $0
            }
            addSubview(control)
            corners = control
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func changed() { onChange?() }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit is NSSlider ? hit : nil
    }

    func update(text: String, selection: CGRect?, area: CGRect) {
        let active = selection != nil
        label.stringValue = text
        let textWidth = ceil(label.intrinsicContentSize.width)
        let controlsWidth = (corners?.frame.width ?? 0) + 121
        let w = min(area.width - 8, textWidth + (active ? controlsWidth : 24))
        let h: CGFloat = active ? 22 : 26
        let x = max(4, min(area.width - w - 4, selection?.minX ?? (area.width - w) / 2))
        let y = selection.map { $0.minY >= 30 ? $0.minY - 26 : $0.minY + 7 } ?? 42
        frame = CGRect(x: x.rounded(), y: y, width: w, height: h)
        layer?.backgroundColor =
            active ? CaptureBar.blue.cgColor : NSColor.black.withAlphaComponent(0.70).cgColor
        label.frame = CGRect(x: active ? 8 : 12, y: (h - 16) / 2, width: textWidth + 1, height: 16)
        corners?.isHidden = !active
        corners?.setFrameOrigin(CGPoint(x: textWidth + 21, y: 1))
        sun.isHidden = !active
        sun.frame = CGRect(x: w - 88, y: 4, width: 14, height: 14)
        slider.isHidden = !active
        slider.frame = CGRect(x: w - 71, y: 1, width: 66, height: 20)
    }
}

final class ShadeCell: NSSliderCell {
    override func drawBar(inside rect: NSRect, flipped: Bool) {
        NSColor.white.withAlphaComponent(0.18).setFill()
        NSBezierPath(
            roundedRect: CGRect(x: rect.minX + 4, y: rect.midY - 1.5, width: rect.width - 8, height: 3),
            xRadius: 1.5, yRadius: 1.5
        ).fill()
    }
    override func drawKnob(_ knobRect: NSRect) {
        NSColor.white.setFill()
        NSBezierPath(ovalIn: CGRect(x: knobRect.midX - 6, y: knobRect.midY - 6, width: 12, height: 12)).fill()
    }
}
