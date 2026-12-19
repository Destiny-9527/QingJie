import AppKit
import ScreenCaptureKit

enum CaptureMode: Int, CaseIterable {
    case area, window, full, long, ocr, translate
    var title: String { ["区域截图", "窗口截图", "截取当前屏幕", "滚动长截图", "截图提取文字", "截图 AI 翻译"][rawValue] }
    var icon: String {
        ["viewfinder", "macwindow", "display", "arrow.up.and.down", "text.viewfinder", "translate"][rawValue]
    }
    var hint: String {
        switch self {
        case .window: return "点按要截取的窗口"
        case .long: return "框选滚动内容，尽量避开侧栏和浮动按钮"
        case .ocr: return "框选要提取的文字"
        case .translate: return "框选要翻译的文字"
        default: return "拖动框选  ·  单击选择窗口  ·  回车复制"
        }
    }
}

struct CaptureSource {
    let filter: SCContentFilter
    let size: CGSize
    let scale: CGFloat

    init(display: SCDisplay, screen: NSScreen, excluding windows: [SCWindow] = []) {
        filter = SCContentFilter(display: display, excludingWindows: windows)
        filter.includeMenuBar = true
        size = screen.frame.size
        scale = screen.backingScaleFactor
    }
    init(window: SCWindow) {
        filter = SCContentFilter(desktopIndependentWindow: window)
        size = filter.contentRect.size
        scale = CGFloat(filter.pointPixelScale)
    }

    func capture(_ rect: CGRect? = nil) async throws -> Shot {
        let config = SCStreamConfiguration()
        let target = rect?.size ?? size
        config.width = Int((target.width * scale).rounded())
        config.height = Int((target.height * scale).rounded())
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.captureResolution = .best
        if let rect { config.sourceRect = rect }
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return Shot(image: image, scale: scale)
    }
}

@MainActor
final class CaptureController {
    private var overlays: [Surface] = []
    private var fetching = false
    private var previous: NSRunningApplication?
    private var scrolling: ScrollSession?
    private var observer: NSObjectProtocol?

    func start(_ mode: CaptureMode) {
        if let scrolling {
            if mode == .long { scrolling.finish() } else { scrolling.bringForward() }
            return
        }
        guard !fetching else { return }
        if !overlays.isEmpty {
            dismiss()
            return
        }
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            Self.showPermissionHelp()
            return
        }
        previous = NSWorkspace.shared.frontmostApplication
        fetching = true
        Task {
            defer { fetching = false }
            do {
                try await Task.sleep(for: .milliseconds(160))
                let content = try await SCShareableContent.excludingDesktopWindows(
                    false, onScreenWindowsOnly: true)
                let primary = NSScreen.atPointer
                let screens = mode == .full ? [primary] : NSScreen.screens
                let order =
                    (CGWindowListCopyWindowInfo(
                        [.optionOnScreenOnly, .excludeDesktopElements],
                        kCGNullWindowID) as? [[String: Any]] ?? [])
                    .compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value }
                let windows = content.windows.filter { $0.windowLayer == 0 && $0.isOnScreen }
                var ready: [(NSScreen, Shot, [WindowHit])] = []
                for screen in screens {
                    guard let display = content.displays.first(where: { $0.displayID == screen.displayID })
                    else { continue }
                    let shot = try await CaptureSource(display: display, screen: screen).capture()
                    if mode == .full {
                        Canvas.edit(shot)
                        return
                    }
                    let hits = order.compactMap { id -> WindowHit? in
                        guard let win = windows.first(where: { $0.windowID == id }) else { return nil }
                        let box = win.frame.intersection(display.frame)
                        guard box.width > 2, box.height > 2 else { return nil }
                        return WindowHit(
                            id: id, rect: box.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY))
                    }
                    ready.append((screen, shot, hits))
                }
                guard !ready.isEmpty else { throw CocoaError(.fileReadUnknown) }
                for (screen, shot, hits) in ready {
                    let win = Surface(title: "", size: screen.frame.size, style: [.borderless])
                    win.level = .screenSaver
                    win.hasShadow = false
                    win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
                    win.acceptsMouseMovedEvents = true
                    win.setFrame(screen.frame, display: false)
                    let canvas = Canvas(shot, mode: mode, hits: hits)
                    win.contentView = canvas
                    canvas.onStart = { [weak self, weak win] in
                        for other in self?.overlays ?? [] where other !== win {
                            other.orderOut(nil)
                        }
                    }
                    canvas.onPick = { [weak self] id in
                        guard let self, let target = windows.first(where: { $0.windowID == id }) else { return }
                        self.dismiss(restore: false)
                        self.fetching = true
                        Task {
                            defer { self.fetching = false }
                            do { Canvas.edit(try await CaptureSource(window: target).capture()) } catch {
                                self.failed(error)
                            }
                        }
                    }
                    canvas.onCommand = { [weak self] command, result, selection in
                        guard let self else { return }
                        if command == .scroll {
                            self.dismiss()
                            let session = ScrollSession(rect: selection, screen: screen)
                            self.scrolling = session
                            session.onEnd = { [weak self] in self?.scrolling = nil }
                            session.begin()
                        } else {
                            dispatchResult(command, result) {
                                self.dismiss(
                                    restore: command == .copy || command == .cancel || command == .save)
                            }
                        }
                    }
                    win.onClose = { [weak self] in self?.dismiss() }
                    overlays.append(win)
                    win.show(key: screen.displayID == primary.displayID)
                    win.makeFirstResponder(canvas)
                    canvas.hover(canvas.convert(win.mouseLocationOutsideOfEventStream, from: nil))
                }
                observer = NotificationCenter.default.addObserver(
                    forName: NSApplication.didChangeScreenParametersNotification,
                    object: nil, queue: .main
                ) { [weak self] _ in
                    Task { @MainActor in self?.dismiss() }
                }
            } catch { failed(error) }
        }
    }

    private func dismiss(restore: Bool = true) {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
        let windows = overlays
        overlays.removeAll()
        for win in windows {
            win.onClose = nil
            win.close()
        }
        NSCursor.arrow.set()
        if restore && previous?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previous?.activate()
        }
        previous = nil
    }
    private func failed(_ error: Error) {
        dismiss()
        if !CGPreflightScreenCaptureAccess() {
            Self.showPermissionHelp()
        } else {
            alert("无法截取画面", error.localizedDescription)
        }
    }

    static func showPermissionHelp() {
        let dialog = NSAlert()
        dialog.messageText = "允许轻截读取屏幕"
        dialog.informativeText = "在「隐私与安全性 → 屏幕与系统音频录制」中允许轻截，然后按系统提示重新打开应用。图片留在本机，AI 翻译时仅发送文字。"
        dialog.addButton(withTitle: "打开系统设置")
        dialog.addButton(withTitle: "稍后")
        NSApp.activate(ignoringOtherApps: true)
        if dialog.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(
                URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        }
    }
}
