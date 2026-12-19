import AppKit
import ScreenCaptureKit

// 预览与蓝框共用一个不接收鼠标事件的窗口，由取屏过滤器一并排除。
final class ScrollOutline: NSView {
    private(set) var thumbnail: Shot?
    private(set) var previewFrame = CGRect.zero
    var reservedTop: CGFloat = 0

    func update(_ stack: Stitcher) {
        let inset = min(12, min(bounds.width, bounds.height) / 12)
        let width = min(216, max(100, bounds.width * 0.24), bounds.width * 0.44)
        let limit = CGSize(width: width, height: bounds.height - inset * 2 - reservedTop)
        guard let shot = stack.preview(fitting: limit) else { return }
        let old = previewFrame
        thumbnail = shot
        previewFrame = CGRect(
            x: bounds.maxX - inset - shot.size.width, y: inset, width: shot.size.width, height: shot.size.height
        )
        setNeedsDisplay((old.isEmpty ? previewFrame : old.union(previewFrame)).insetBy(dx: -16, dy: -16))
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill(using: .copy)
        let border = NSBezierPath(rect: bounds.insetBy(dx: 1, dy: 1))
        border.lineWidth = 2
        CaptureBar.blue.setStroke()
        border.stroke()
        guard let thumbnail, let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.setShadow(
            offset: CGSize(width: 0, height: -2), blur: 10, color: NSColor.black.withAlphaComponent(0.4).cgColor
        )
        context.setFillColor(NSColor.white.cgColor)
        context.fill(previewFrame.insetBy(dx: -1.5, dy: -1.5))
        context.restoreGState()
        context.draw(thumbnail.image, in: previewFrame)
    }
}

@MainActor
final class ScrollSession {
    private let rect: CGRect
    private let screen: NSScreen
    private let panel = NSPanel(
        contentRect: CGRect(x: 0, y: 0, width: 482, height: 72),
        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let outline = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
    let preview = ScrollOutline()
    private let title = NSTextField(labelWithString: "正在读取第一帧…")
    private let note = NSTextField(labelWithString: "请先保持画面静止")
    private var task: Task<Void, Never>?
    private var stack: Stitcher?
    private var stopping = false
    private var ended = false
    var onEnd: (() -> Void)?

    init(rect: CGRect, screen: NSScreen) {
        self.rect = rect
        self.screen = screen
    }
    func begin() {
        let box = CGRect(
            x: screen.frame.minX + rect.minX, y: screen.frame.maxY - rect.maxY, width: rect.width,
            height: rect.height)
        outline.setFrame(box.insetBy(dx: -2, dy: -2), display: false)
        outline.level = .floating
        outline.ignoresMouseEvents = true
        outline.backgroundColor = .clear
        outline.isOpaque = false
        outline.hasShadow = false
        outline.isReleasedWhenClosed = false
        outline.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        outline.contentView = preview
        panel.isReleasedWhenClosed = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.contentView = makeControls()
        let area = screen.visibleFrame.insetBy(dx: 8, dy: 8)
        var y = box.minY - panel.frame.height - 8
        if y < area.minY { y = min(box.maxY + 8, area.maxY - panel.frame.height) }
        let x = max(area.minX, min(box.midX - panel.frame.width / 2, area.maxX - panel.frame.width))
        panel.setFrameOrigin(CGPoint(x: x, y: y))
        if panel.frame.intersects(box) {
            preview.reservedTop = max(0, outline.frame.maxY - panel.frame.minY)
        }
        outline.orderFrontRegardless()
        panel.orderFrontRegardless()
        task = Task { [weak self] in await self?.sample() }
    }
    func makeControls() -> NSView {
        let container = NSView(frame: panel.contentView!.bounds)
        let icon = NSImageView(frame: CGRect(x: 18, y: 23, width: 26, height: 26))
        icon.image = symbol("arrow.up.and.down", "滚动长截图").withSymbolConfiguration(
            .init(pointSize: 20, weight: .semibold))
        icon.contentTintColor = .controlAccentColor
        title.frame = CGRect(x: 56, y: 37, width: 260, height: 20)
        title.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        title.textColor = .labelColor
        note.frame = CGRect(x: 56, y: 16, width: 264, height: 17)
        note.textColor = .secondaryLabelColor
        note.font = .systemFont(ofSize: 12)
        let done = ActionButton("完成") { [weak self] in self?.finish() }
        let cancel = ActionButton("取消") { [weak self] in self?.end() }
        done.controlSize = .large
        cancel.controlSize = .large
        done.frame = CGRect(x: 394, y: 17, width: 74, height: 38)
        done.bezelColor = .controlAccentColor
        cancel.frame = CGRect(x: 318, y: 17, width: 70, height: 38)
        for item in [icon, title, note, done, cancel] { container.addSubview(item) }
        return glassSurface(container, radius: 28, floating: true)
    }
    func accept(_ frame: Shot) throws -> Bool {
        if let stack {
            switch stack.append(frame) {
            case .added:
                note.stringValue = "已拼接 · 继续缓慢向下滚动"
            case .retry:
                note.stringValue = "未匹配，请稍微往回滚，再慢慢向下"
                return true
            case .still: return true
            case .limit:
                note.stringValue = "图片已达内存上限，请点击完成"
                return false
            }
        } else {
            guard let first = Stitcher(frame) else { throw CocoaError(.fileReadUnknown) }
            stack = first
            note.stringValue = "在蓝框内慢慢向下滚动，结束后点完成"
        }
        if let stack {
            preview.update(stack)
            title.stringValue = "长截图   \(frame.image.width) × \(stack.height) px    ·    \(stack.count) 帧"
        }
        return true
    }

    private func sample() async {
        do {
            try await Task.sleep(for: .milliseconds(200))
            // 控制条展示后再查询窗口，按窗口 ID 排除，保留屏幕上其他贴图。
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == screen.displayID }) else {
                throw CocoaError(.fileReadUnknown)
            }
            let ids = [panel.windowNumber, outline.windowNumber]
            let controls = content.windows.filter { ids.contains(Int($0.windowID)) }
            let source = CaptureSource(display: display, screen: screen, excluding: controls)
            while !Task.isCancelled {
                let last = stopping
                let frame = try await source.capture(rect)
                guard !ended else { return }
                if try !accept(frame) {
                    task = nil
                    if stopping { present() }
                    return
                }
                if last {
                    present()
                    return
                }
                try await Task.sleep(for: .milliseconds(240))
            }
        } catch {
            guard !ended else { return }
            if stack != nil {
                note.stringValue = "取屏已停止，可保留已拼接的部分"
                task = nil
                if stopping { present() }
            } else {
                end()
                alert("长截图启动失败", error.localizedDescription)
            }
        }
    }
    func bringForward() { panel.orderFrontRegardless() }
    func finish() {
        if task == nil {
            present()
            return
        }
        stopping = true
        title.stringValue = "正在合成图片…"
    }
    private func present() {
        guard !ended else { return }
        let result = stack?.finish()
        end()
        if let result { Canvas.edit(result) } else { alert("无法合成长截图", "请缩小截取范围后重试。") }
    }
    private func end() {
        ended = true
        task?.cancel()
        task = nil
        panel.orderOut(nil)
        outline.orderOut(nil)
        onEnd?()
    }
}
