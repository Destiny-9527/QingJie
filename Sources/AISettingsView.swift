import AppKit
import SwiftUI

struct AISettingsView: View {
    @State private var settings = AIStore.shared.settings ?? AISettings()
    @State private var secret = ""
    @State private var error = ""
    @State private var deleting = false
    var finish: () -> Void

    static let size = CGSize(width: 550, height: 422)
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(systemName: "translate")
                    .font(.system(size: 23, weight: .medium))
                    .foregroundStyle(.tint)
                    .frame(width: 48, height: 48)
                    .glassControls()
                VStack(alignment: .leading, spacing: 4) {
                    Text("AI 翻译").font(.title2.bold())
                    Text("使用兼容 OpenAI Chat Completions 的服务。")
                        .foregroundStyle(.secondary)
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 15, verticalSpacing: 13) {
                GridRow {
                    Text("Base URL")
                    TextField("https://example.com/v1", text: $settings.baseURL)
                        .autocorrectionDisabled()
                }
                GridRow {
                    Text("API Key")
                    SecureField(AIStore.shared.settings == nil ? "保存在本机钥匙串" : "已保存，留空沿用同一地址的密钥", text: $secret)
                }
                GridRow {
                    Text("模型名称")
                    TextField(AISettings().model, text: $settings.model)
                }
            }
            .textFieldStyle(.roundedBorder)
            .controlSize(.large)
            .padding(16)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            if let url = try? settings.endpoint() {
                Text("请求地址  \(url.absoluteString)").font(.caption.monospaced()).lineLimit(2).truncationMode(
                    .middle)
            } else {
                Text("可填服务根地址、带 /v1 的地址或完整的 /chat/completions 地址。").font(.callout).foregroundStyle(.secondary)
            }
            Label(
                error.isEmpty ? "图片留在本机。仅在使用 AI 翻译时发送原文，保存设置不会发起请求。" : error,
                systemImage: error.isEmpty ? "lock" : "exclamationmark.triangle"
            )
            .font(.callout).foregroundStyle(error.isEmpty ? Color.secondary : Color.orange)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack {
                if AIStore.shared.settings != nil {
                    Button("清除配置", role: .destructive) { deleting = true }.glassButton()
                }
                Spacer()
                Button("取消") { finish() }.glassButton().keyboardShortcut(.cancelAction)
                Button("保存") {
                    do {
                        try AIStore.shared.save(settings, key: secret)
                        secret = ""
                        finish()
                    } catch { self.error = error.localizedDescription }
                }.glassButton(primary: true).keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .padding(24)
        .frame(width: Self.size.width, height: Self.size.height)
        .background { WindowWash() }
        .confirmationDialog("清除已保存的地址、模型及钥匙串中的 API Key？", isPresented: $deleting) {
            Button("清除配置", role: .destructive) {
                do {
                    try AIStore.shared.clear()
                    finish()
                } catch { self.error = error.localizedDescription }
            }
        }
    }
}

@MainActor
enum AISetup {
    private static weak var current: Surface?
    static func show() {
        if let current {
            current.show()
            return
        }
        let win = Surface(
            title: "轻截 · 翻译设置", size: AISettingsView.size, style: [.titled, .closable])
        current = win
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.contentView = NSHostingView(rootView: AISettingsView { [weak win] in win?.close() })
        win.center()
        win.show()
    }
}
