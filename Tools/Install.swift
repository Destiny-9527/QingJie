import AppKit
import Darwin

// 构建脚本在调用前已验签并备份。原位替换时不强退应用，不把正在编辑的窗口关掉。
func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

guard CommandLine.arguments.count == 3 else { fail("请从 build.sh 运行更新。") }
let staged = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
let current = URL(fileURLWithPath: CommandLine.arguments[2]).standardizedFileURL
let files = FileManager.default
let replacing = files.fileExists(atPath: current.path)
guard let bundle = Bundle(url: staged), let identifier = bundle.bundleIdentifier,
    let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
    !replacing || Bundle(url: current)?.bundleIdentifier == identifier
else { fail("应用标识不一致，保留现有应用。") }

func instances() -> [NSRunningApplication] {
    NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter {
        !$0.isTerminated
            && $0.bundleURL?.resolvingSymlinksInPath().path == current.resolvingSymlinksInPath().path
    }
}

func waitUntil(_ ready: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(15)
    while !ready() && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }
    return ready()
}

func restart() -> Bool {
    let config = NSWorkspace.OpenConfiguration()
    config.activates = false
    config.arguments = ["--report-screen-access"]
    var completed = false
    var process: NSRunningApplication?
    NSWorkspace.shared.openApplication(at: current, configuration: config) { app, error in
        process = app
        if let error { print(error.localizedDescription) }
        completed = true
    }
    guard waitUntil({ completed }), let app = process else { return false }
    guard waitUntil({ app.isFinishedLaunching || app.isTerminated }), !app.isTerminated,
        instances().contains(where: { $0.processIdentifier == app.processIdentifier })
    else { return false }
    let report = files.temporaryDirectory.appendingPathComponent("qingjie-access-\(app.processIdentifier)")
    if let status = try? String(contentsOf: report, encoding: .utf8) {
        print("轻截自检 · 屏幕录制\(status)")
        try? files.removeItem(at: report)
    }
    return true
}

func swap() -> Bool {
    renamex_np(current.path, staged.path, UInt32(RENAME_SWAP)) == 0
}

if !replacing {
    try files.moveItem(at: staged, to: current)
    print("已安装轻截 \(version)")
    exit(0)
}

let running = instances()
if !running.isEmpty {
    guard
        let windows = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
    else { fail("无法确认编辑状态，请退出轻截后再更新。") }
    for app in running {
        let hasWindow = windows.contains {
            ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == app.processIdentifier
        }
        if app.isActive || hasWindow { fail("请先完成截图、关闭贴图或设置窗口，再更新轻截。") }
    }
    for app in running where !app.terminate() { fail("轻截仍在使用中，保留原版。") }
    guard waitUntil({ instances().isEmpty }) else { fail("正在等待轻截退出，未替换应用。") }
}

guard swap() else {
    let reason = String(cString: strerror(errno))
    if !running.isEmpty { _ = restart() }
    fail("无法完成替换，保留原版。\(reason)")
}
if !running.isEmpty && !restart() {
    guard instances().isEmpty, swap() else {
        fail("未能确认新版本启动，旧版备份在 .build/previous-release.zip。")
    }
    let restored = restart()
    fail(restored ? "新版启动失败，已恢复并重启原版。" : "已恢复原版，请手动启动轻截。")
}
print(running.isEmpty ? "已更新轻截 \(version)" : "已更新轻截 \(version)，并在后台重新启动。")
