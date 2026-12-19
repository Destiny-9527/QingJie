import AppKit

@MainActor
func alert(_ title: String, _ message: String) {
    NSApp.activate(ignoringOtherApps: true)
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = message
    alert.window.level = .screenSaver
    alert.runModal()
}

@MainActor
func symbol(_ name: String, _ title: String) -> NSImage {
    NSImage(systemSymbolName: name, accessibilityDescription: title)
        ?? NSImage(systemSymbolName: "square", accessibilityDescription: title)!
}

// 不在磁盘恢复上次打开的截图。窗口关闭时释放它持有的图片。
final class Surface: NSWindow {
    private static var visible: [Surface] = []
    var onClose: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    init(
        title: String, size: CGSize,
        style: NSWindow.StyleMask = [.titled, .closable, .resizable, .miniaturizable]
    ) {
        super.init(
            contentRect: CGRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        self.title = title
        isRestorable = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    }

    func show(key: Bool = true) {
        if !Surface.visible.contains(self) { Surface.visible.append(self) }
        if key {
            NSApp.activate(ignoringOtherApps: true)
            makeKeyAndOrderFront(nil)
        } else {
            orderFrontRegardless()
        }
    }

    override func close() {
        let callback = onClose
        onClose = nil
        super.close()
        Surface.visible.removeAll { $0 === self }
        callback?()
    }
    override func cancelOperation(_ sender: Any?) { close() }
}

final class ActionButton: NSButton {
    private var handler: () -> Void
    init(_ label: String, image name: String? = nil, action: @escaping () -> Void) {
        handler = action
        super.init(frame: .zero)
        title = label
        if let name {
            image = symbol(name, label)
            imagePosition = label.isEmpty ? .imageOnly : .imageLeading
        }
        bezelStyle = .rounded
        target = self
        self.action = #selector(invoke)
        sizeToFit()
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func invoke() { handler() }
}

final class PinView: NSImageView {
    private let shot: Shot
    private var zoom: CGFloat = 1
    private var opacity: CGFloat = 1

    init(_ shot: Shot) {
        self.shot = shot
        super.init(frame: CGRect(origin: .zero, size: shot.size))
        image = shot.picture
        imageScaling = .scaleProportionallyUpOrDown
        toolTip = "拖动移动 · 滚轮缩放 · ⌥ 滚轮调整透明度 · 双击关闭"
    }
    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    static func show(_ shot: Shot) {
        let view = PinView(shot)
        let win = Surface(title: "贴图", size: shot.size, style: [.borderless])
        win.contentView = view
        win.level = .floating
        win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        win.hasShadow = true
        win.isOpaque = false
        win.backgroundColor = .clear
        let screen = NSScreen.atPointer.visibleFrame
        view.resize(min(1, screen.width * 0.8 / shot.size.width, screen.height * 0.8 / shot.size.height))
        win.setFrameOrigin(CGPoint(x: screen.midX - win.frame.width / 2, y: screen.midY - win.frame.height / 2))
        win.show()
        win.makeFirstResponder(view)
    }
    private func resize(_ value: CGFloat) {
        guard let win = window else { return }
        zoom = min(6, max(0.005, value))
        let w = shot.size.width * zoom
        let h = shot.size.height * zoom
        win.setFrame(
            CGRect(x: win.frame.midX - w / 2, y: win.frame.midY - h / 2, width: w, height: h), display: true)
    }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { window?.close() } else { window?.performDrag(with: event) }
    }
    override func scrollWheel(with event: NSEvent) {
        let dy = max(-2, min(2, event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.06 : 1)))
        if event.modifierFlags.contains(.option) {
            opacity = min(1, max(0.12, opacity + dy * 0.05))
            window?.alphaValue = opacity
        } else {
            resize(zoom * pow(1.09, dy))
        }
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { window?.close() } else { super.keyDown(with: event) }
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command) {
            switch event.charactersIgnoringModifiers {
            case "c": shot.copy()
            case "s": _ = shot.save()
            case "w": window?.close()
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        for title in ["复制图片", "保存为 PNG…", "恢复原始大小", "透明度 100%", "透明度 75%", "透明度 50%", "透明度 25%", "关闭贴图"] {
            let item = menu.addItem(withTitle: title, action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            item.tag = menu.items.count - 1
        }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
    @objc private func choose(_ sender: NSMenuItem) {
        switch sender.tag {
        case 0: shot.copy()
        case 1: _ = shot.save()
        case 2: resize(1)
        case 3...6:
            opacity = 1 - 0.25 * CGFloat(sender.tag - 3)
            window?.alphaValue = opacity
        default: window?.close()
        }
    }
}

extension NSScreen {
    static var atPointer: NSScreen { screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? screens[0] }
    var displayID: CGDirectDisplayID { (deviceDescription[.init("NSScreenNumber")] as! NSNumber).uint32Value }
}
