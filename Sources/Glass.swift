import AppKit
import SwiftUI

// 控件放在玻璃的 contentView 里。窗口、截图和导出图像互相独立。
@MainActor
func glassSurface(_ content: NSView, radius: CGFloat, floating: Bool = false) -> NSView {
    let frame = content.frame
    content.frame.origin = .zero
    content.autoresizingMask = [.width, .height]
    if #available(macOS 26.0, *) {
        let glass = NSGlassEffectView(frame: frame)
        glass.style = .regular
        glass.cornerRadius = radius
        glass.contentView = content
        return glass
    }
    let material = NSVisualEffectView(frame: frame)
    material.blendingMode = floating ? .behindWindow : .withinWindow
    material.material = .popover
    material.state = .active
    material.wantsLayer = true
    material.layer?.cornerRadius = radius
    material.layer?.cornerCurve = .continuous
    material.layer?.masksToBounds = true
    material.addSubview(content)
    return material
}

extension ActionButton {
    func useGlass(primary: Bool = false) {
        if #available(macOS 26.0, *) { bezelStyle = .glass }
        controlSize = .large
        if primary { bezelColor = .controlAccentColor }
    }
}

extension View {
    @ViewBuilder
    func glassButton(primary: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            if primary { self.buttonStyle(.glassProminent) } else { self.buttonStyle(.glass) }
        } else {
            if primary { self.buttonStyle(.borderedProminent) } else { self.buttonStyle(.bordered) }
        }
    }

    @ViewBuilder
    func glassControls() -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: Capsule())
        } else {
            self.background(.regularMaterial, in: Capsule())
        }
    }
}

// 标题区的一点天蓝色沿用应用图标，下方留出中性的阅读背景。
struct WindowWash: View {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            if !opaque {
                RadialGradient(
                    colors: [.cyan.opacity(0.15), .clear], center: .topLeading, startRadius: 0, endRadius: 320)
                RadialGradient(
                    colors: [.blue.opacity(0.10), .clear], center: .topTrailing, startRadius: 0, endRadius: 340)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}
