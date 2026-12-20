import AppKit

// 框选、标注和独立编辑共用同一套点数。Retina 倍率仅在生成最终图片时换算。
final class RadiusControl: NSView {
    private let value = NSTextField(labelWithString: "")
    private let slider = NSSlider()
    private let change: (CGFloat) -> Void

    init(
        _ name: String, radius: CGFloat, compact: Bool = false, onBlue: Bool = false,
        change: @escaping (CGFloat) -> Void
    ) {
        self.change = change
        super.init(frame: CGRect(x: 0, y: 0, width: compact ? 158 : 260, height: compact ? 20 : 28))
        let inset: CGFloat = compact ? 33 : 67
        let label = NSTextField(labelWithString: compact ? "圆角" : name)
        label.font = .systemFont(ofSize: compact ? 12 : 13, weight: .medium)
        label.textColor = onBlue ? .white : .labelColor
        label.frame = CGRect(x: 0, y: (bounds.height - 18) / 2, width: inset, height: 18)
        addSubview(label)
        value.font = .monospacedDigitSystemFont(ofSize: compact ? 11 : 12, weight: .medium)
        value.textColor = onBlue ? .white : .secondaryLabelColor
        value.alignment = .right
        value.frame = CGRect(x: bounds.width - 42, y: (bounds.height - 16) / 2, width: 42, height: 16)
        addSubview(value)
        if onBlue { slider.cell = ShadeCell() }
        slider.frame = CGRect(x: inset, y: 0, width: value.frame.minX - inset, height: bounds.height)
        slider.controlSize = compact ? .small : .regular
        slider.isContinuous = true
        slider.minValue = 0
        slider.maxValue = 64
        slider.target = self
        slider.action = #selector(changed)
        slider.toolTip = name + " · 拖到最左侧恢复直角"
        slider.setAccessibilityLabel(name)
        addSubview(slider)
        display(radius)
    }
    required init?(coder: NSCoder) { fatalError() }
    func display(_ radius: CGFloat) {
        slider.doubleValue = Double(radius)
        updateLabel()
    }
    private func updateLabel() {
        value.stringValue = "\(Int(slider.doubleValue.rounded())) pt"
        slider.setAccessibilityValueDescription(value.stringValue)
    }
    @objc private func changed() {
        updateLabel()
        change(CGFloat(slider.doubleValue.rounded()))
    }
}
