import AppKit
import Carbon.HIToolbox
import SwiftUI

struct Shortcut: Codable, Equatable {
    let code: UInt32
    let modifiers: UInt32

    static let names: [UInt32: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B", 12: "Q",
        13: "W", 14: "E",
        15: "R", 16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9",
        26: "7", 27: "-",
        28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 37: "L", 38: "J", 39: "'",
        40: "K", 41: ";",
        42: "\\", 43: ",", 44: "/", 45: "N", 46: "M", 47: ".", 49: "空格", 50: "\u{60}", 96: "F5", 97: "F6",
        98: "F7", 99: "F3",
        100: "F8", 101: "F9", 103: "F11", 109: "F10", 111: "F12", 118: "F4", 120: "F2", 122: "F1",
    ]
    var label: String {
        var text = ""
        for (flag, name) in [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")] {
            if modifiers & UInt32(flag) != 0 { text += name }
        }
        return text + (Self.names[code] ?? "?")
    }
    static func standard(_ mode: CaptureMode) -> Shortcut {
        Shortcut(code: [0, 13, 3, 1, 31, 17][mode.rawValue], modifiers: UInt32(controlKey | optionKey))
    }
    static func from(_ event: NSEvent) -> Shortcut? {
        let key = UInt32(event.keyCode)
        guard names[key] != nil else { return nil }
        var flags: UInt32 = 0
        let mapping: [(NSEvent.ModifierFlags, Int)] = [
            (.control, controlKey), (.option, optionKey), (.command, cmdKey), (.shift, shiftKey),
        ]
        for (flag, carbon) in mapping where event.modifierFlags.contains(flag) { flags |= UInt32(carbon) }
        guard flags & UInt32(controlKey | optionKey | cmdKey) != 0 || key >= 96 else { return nil }
        return Shortcut(code: key, modifiers: flags)
    }
}

@MainActor
final class Shortcuts {
    private var hotkeys: [CaptureMode: EventHotKeyRef] = [:]
    private var installed: EventHandlerRef?
    private let store: UserDefaults
    var onTrigger: ((CaptureMode) -> Void)?
    var onChange: (() -> Void)?

    init(store: UserDefaults = .standard) {
        self.store = store
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var key = EventHotKeyID()
                let status = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, numericCast(MemoryLayout<EventHotKeyID>.size), nil, &key)
                guard status == noErr, key.signature == 0x514A_6965,
                    let mode = CaptureMode(rawValue: Int(key.id))
                else {
                    return OSStatus(eventNotHandledErr)
                }
                let owner = Unmanaged<Shortcuts>.fromOpaque(context).takeUnretainedValue()
                DispatchQueue.main.async { owner.onTrigger?(mode) }
                return noErr
            }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &installed)
        resume()
    }
    deinit {
        if let installed { RemoveEventHandler(installed) }
        for ref in hotkeys.values { UnregisterEventHotKey(ref) }
    }
    func shortcut(_ mode: CaptureMode) -> Shortcut {
        if let data = store.data(forKey: "key.\(mode.rawValue)"),
            let saved = try? JSONDecoder().decode(Shortcut.self, from: data)
        {
            return saved
        }
        return .standard(mode)
    }
    func active(_ mode: CaptureMode) -> Bool { hotkeys[mode] != nil && installed != nil }
    func pause() {
        for ref in hotkeys.values { UnregisterEventHotKey(ref) }
        hotkeys.removeAll()
    }
    func resume() {
        for mode in CaptureMode.allCases where hotkeys[mode] == nil {
            let key = shortcut(mode)
            let id = EventHotKeyID(signature: 0x514A_6965, id: UInt32(mode.rawValue))
            var ref: EventHotKeyRef?
            if RegisterEventHotKey(key.code, key.modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr {
                hotkeys[mode] = ref
            }
        }
        onChange?()
    }
    func set(_ key: Shortcut, for mode: CaptureMode) -> Bool {
        guard !CaptureMode.allCases.contains(where: { $0 != mode && shortcut($0) == key }) else { return false }
        let old = shortcut(mode)
        pause()
        store.set(try? JSONEncoder().encode(key), forKey: "key.\(mode.rawValue)")
        resume()
        if active(mode) { return true }
        pause()
        store.set(try? JSONEncoder().encode(old), forKey: "key.\(mode.rawValue)")
        resume()
        return false
    }
    func reset() {
        pause()
        for mode in CaptureMode.allCases { store.removeObject(forKey: "key.\(mode.rawValue)") }
        resume()
    }
}

@MainActor
final class Preferences {
    private let keys: Shortcuts
    private var buttons: [CaptureMode: ActionButton] = [:]
    private let note = NSTextField(wrappingLabelWithString: "")
    private var monitor: Any?
    private var resignObserver: NSObjectProtocol?
    private weak var window: Surface?
    var take: ((CaptureMode) -> Void)?

    init(_ keys: Shortcuts) { self.keys = keys }
    func show() {
        (window ?? makeWindow()).show()
    }
    func makeWindow() -> Surface {
        let win = Surface(title: "轻截", size: CGSize(width: 482, height: 534), style: [.titled, .closable])
        window = win
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden
        win.isMovableByWindowBackground = true
        let root = win.contentView!
        let wash = NSHostingView(rootView: WindowWash())
        wash.frame = root.bounds
        wash.autoresizingMask = [.width, .height]
        root.addSubview(wash)

        let icon = NSImageView(frame: CGRect(x: 20, y: 452, width: 72, height: 72))
        icon.image = NSApp.applicationIconImage
        root.addSubview(icon)
        let heading = NSTextField(labelWithString: "轻截")
        heading.font = .systemFont(ofSize: 25, weight: .bold)
        heading.frame = CGRect(x: 101, y: 490, width: 270, height: 32)
        root.addSubview(heading)
        let sub = NSTextField(labelWithString: "从菜单栏或快捷键开始 · 不保留截图历史")
        sub.textColor = .secondaryLabelColor
        sub.frame = CGRect(x: 101, y: 464, width: 355, height: 19)
        root.addSubview(sub)

        let list = NSView(frame: CGRect(x: 22, y: 140, width: 438, height: 298))
        for mode in CaptureMode.allCases {
            let y = 245 - CGFloat(mode.rawValue) * 48
            if mode.rawValue > 0 {
                let line = NSBox(frame: CGRect(x: 55, y: y + 48, width: 365, height: 1))
                line.boxType = .separator
                list.addSubview(line)
            }
            let image = NSImageView(frame: CGRect(x: 19, y: y + 13, width: 23, height: 22))
            image.image = symbol(mode.icon, mode.title).withSymbolConfiguration(
                .init(pointSize: 16, weight: .medium))
            image.contentTintColor = .controlAccentColor
            list.addSubview(image)
            let label = NSTextField(labelWithString: mode.title)
            label.font = .systemFont(ofSize: 14, weight: .medium)
            label.frame = CGRect(x: 55, y: y + 14, width: 197, height: 20)
            list.addSubview(label)
            let button = ActionButton("") { [weak self] in self?.record(mode) }
            button.setAccessibilityLabel("更改" + mode.title + "快捷键")
            button.frame = CGRect(x: 274, y: y + 8, width: 149, height: 32)
            button.font = .systemFont(ofSize: 14, weight: .medium)
            buttons[mode] = button
            list.addSubview(button)
        }
        root.addSubview(glassSurface(list, radius: 24))
        note.frame = CGRect(x: 30, y: 77, width: 426, height: 47)
        note.font = .systemFont(ofSize: 12)
        root.addSubview(note)
        let reset = ActionButton("恢复默认") { [weak self] in
            self?.stopRecording()
            self?.keys.reset()
            self?.refresh()
        }
        reset.useGlass()
        reset.frame = CGRect(x: 21, y: 22, width: 99, height: 38)
        root.addSubview(reset)
        let ai = ActionButton("AI 翻译设置…", image: "translate") { AISetup.show() }
        ai.useGlass()
        ai.frame = CGRect(x: 126, y: 22, width: 146, height: 38)
        root.addSubview(ai)
        let go = ActionButton("开始截图", image: "viewfinder") { [weak self] in
            self?.window?.close()
            self?.take?(.area)
        }
        go.useGlass(primary: true)
        go.frame = CGRect(x: 327, y: 22, width: 134, height: 38)
        root.addSubview(go)
        win.onClose = { [weak self] in
            guard let self else { return }
            self.stopRecording()
            if let token = self.resignObserver { NotificationCenter.default.removeObserver(token) }
            self.resignObserver = nil
            self.buttons.removeAll()
            self.window = nil
        }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: win, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.stopRecording() }
        }
        refresh()
        win.center()
        return win
    }
    func hide() { window?.close() }
    private func refresh() {
        for (mode, button) in buttons {
            button.bezelColor = nil
            button.title = keys.shortcut(mode).label + (keys.active(mode) ? "" : " · 已占用")
        }
        note.textColor = .secondaryLabelColor
        note.stringValue = "点按右侧按钮修改快捷键。⌃ 是 Control，⌥ 是 Option。\n首次截图需允许屏幕录制。长截图框选后，请缓慢向下滚动。"
    }
    private func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
            keys.resume()
            refresh()
        }
    }
    private func record(_ mode: CaptureMode) {
        stopRecording()
        keys.pause()
        buttons[mode]?.title = "请按快捷键…"
        buttons[mode]?.bezelColor = .controlAccentColor
        note.stringValue = "请按包含 ⌘、⌥ 或 ⌃ 的组合键，或 F1 至 F12。按 Esc 取消。"
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 {
                self.stopRecording()
                return nil
            }
            guard let key = Shortcut.from(event) else {
                NSSound.beep()
                return nil
            }
            self.stopRecording()
            let accepted = self.keys.set(key, for: mode)
            self.refresh()
            if !accepted {
                self.note.textColor = .systemOrange
                self.note.stringValue = "这个快捷键已被占用，请换一个组合。原设置已保留。"
            }
            return nil
        }
    }
}
