import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var item: NSStatusItem!
    private let capture = CaptureController()
    private let shortcuts = Shortcuts()
    private lazy var preferences = Preferences(shortcuts)

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 只有本机更新工具请求时才自检。检查已有授权，不弹出授权请求，也不读取屏幕。
        if CommandLine.arguments.contains("--report-screen-access") {
            let process = ProcessInfo.processInfo.processIdentifier
            let report = FileManager.default.temporaryDirectory.appendingPathComponent(
                "qingjie-access-\(process)")
            let status = CGPreflightScreenCaptureAccess() ? "已授权" : "未授权"
            try? Data(status.utf8).write(to: report, options: .withoutOverwriting)
        }
        let main = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "退出轻截", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(withTitle: "轻截", action: nil, keyEquivalent: "").submenu = appMenu
        let edit = NSMenu(title: "编辑")
        let edits = [
            ("撤销", "undo:", "z"), ("重做", "redo:", "Z"), ("剪切", "cut:", "x"), ("复制", "copy:", "c"),
            ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a"), ("关闭", "performClose:", "w"),
        ]
        for (name, action, key) in edits {
            edit.addItem(withTitle: name, action: NSSelectorFromString(action), keyEquivalent: key)
        }
        main.addItem(withTitle: "编辑", action: nil, keyEquivalent: "").submenu = edit
        NSApp.mainMenu = main
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = symbol("viewfinder", "轻截")
        item.button?.toolTip = "轻截"
        shortcuts.onTrigger = { [weak self] mode in self?.start(mode) }
        shortcuts.onChange = { [weak self] in self?.menu() }
        preferences.take = { [weak self] mode in self?.start(mode) }
        menu()
        if !UserDefaults.standard.bool(forKey: "welcomed") {
            preferences.show()
            UserDefaults.standard.set(true, forKey: "welcomed")
        }
    }
    private func menu() {
        let menu = NSMenu()
        for mode in CaptureMode.allCases {
            let label = shortcuts.active(mode) ? shortcuts.shortcut(mode).label : "快捷键已占用"
            let line = menu.addItem(
                withTitle: mode.title + "     " + label, action: #selector(selectMode(_:)), keyEquivalent: "")
            line.tag = mode.rawValue
            line.image = symbol(mode.icon, mode.title)
            line.target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "AI 翻译设置…", action: #selector(aiSettings), keyEquivalent: "").target = self
        menu.addItem(withTitle: "快捷键设置与使用说明…", action: #selector(settings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "退出轻截", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { preferences.show() }
        return true
    }
    @objc private func aiSettings() { AISetup.show() }
    @objc private func settings() { preferences.show() }
    @objc private func selectMode(_ item: NSMenuItem) {
        if let mode = CaptureMode(rawValue: item.tag) { start(mode) }
    }
    private func start(_ mode: CaptureMode) {
        preferences.hide()
        capture.start(mode)
    }
}

#if !TESTING
    @main
    enum QingJie {
        @MainActor static func main() {
            let application = NSApplication.shared
            application.setActivationPolicy(.accessory)
            let delegate = AppDelegate()
            application.delegate = delegate
            withExtendedLifetime(delegate) { application.run() }
        }
    }
#endif
