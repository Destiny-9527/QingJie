import AppKit
import NaturalLanguage
import SwiftUI
import Vision

enum TextReader {
    // 长截图分段识别。留出上下相邻行，在段中点交界处按文字中心去重。
    static func read(_ image: CGImage) throws -> String {
        var lines: [String] = []
        let strideHeight = 2600
        for y in stride(from: 0, to: image.height, by: strideHeight) {
            try Task.checkCancellation()
            let upper = max(0, y - 144)
            let end = min(image.height, y + strideHeight)
            let lower = min(image.height, end + 144)
            guard
                let part = image.cropping(to: CGRect(x: 0, y: upper, width: image.width, height: lower - upper))
            else { throw CocoaError(.fileReadCorruptFile) }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "en-US", "zh-Hant", "ja-JP", "ko-KR"]
            request.automaticallyDetectsLanguage = true
            request.usesLanguageCorrection = true
            try VNImageRequestHandler(cgImage: part, options: [:]).perform([request])
            for result in request.results ?? [] {
                let center = CGFloat(upper) + (1 - result.boundingBox.midY) * CGFloat(part.height)
                if center >= CGFloat(y), center < CGFloat(end), let line = result.topCandidates(1).first?.string
                {
                    lines.append(line)
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    static func suggestedTarget(_ text: String) -> String {
        let language = NLLanguageRecognizer.dominantLanguage(for: text)
        return language == .simplifiedChinese || language == .traditionalChinese ? "en" : "zh-Hans"
    }
}

@MainActor
enum TextPanel {
    static func show(_ shot: Shot, translate: Bool) {
        makeWindow(shot, translate: translate).show()
    }
    static func makeWindow(_ shot: Shot, translate: Bool) -> Surface {
        let win = Surface(title: "轻截   ·   提取文字与 AI 翻译", size: CGSize(width: 660, height: 570))
        win.titlebarAppearsTransparent = true
        win.contentView = NSHostingView(rootView: TextView(image: shot.image, autoTranslate: translate))
        win.contentMinSize = CGSize(width: 550, height: 440)
        win.center()
        return win
    }
}

private struct TextView: View {
    let image: CGImage
    let autoTranslate: Bool
    @State private var original = ""
    @State private var result = ""
    @State private var status = "正在本机识别文字…"
    @State private var source = ""
    @State private var target = "zh-Hans"
    @State private var busy = true
    @State private var setup = false
    @State private var job: Task<Void, Never>?
    @State private var recognized = false
    private let languages = [
        ("zh-Hans", "简体中文"), ("zh-Hant", "繁體中文"), ("en", "英语"),
        ("ja", "日语"), ("ko", "韩语"), ("fr", "法语"), ("de", "德语"), ("es", "西班牙语"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("识别原文", systemImage: "text.viewfinder").font(.headline)
                Spacer()
                Button {
                    setup = true
                } label: {
                    Image(systemName: "gearshape").frame(width: 18, height: 18)
                }
                .glassButton().help("AI 翻译设置").accessibilityLabel("AI 翻译设置").disabled(busy)
                Button("复制原文", systemImage: "doc.on.doc") { copy(original) }
                    .glassButton().disabled(original.isEmpty)
            }
            editor($original).disabled(busy)
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Picker("原文语言", selection: $source) {
                        Text("自动检测").tag("")
                        languageOptions
                    }
                    .frame(width: 102)
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    Picker("译文语言", selection: $target) { languageOptions }.frame(width: 102)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .buttonStyle(.borderless)
                .padding(.horizontal, 10)
                .frame(height: 36)
                .glassControls()
                .disabled(busy)
                Spacer()
                Button("AI 翻译", systemImage: "translate") { start() }
                    .glassButton(primary: true)
                    .disabled(busy || original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("复制译文", systemImage: "doc.on.doc") { copy(result) }
                    .glassButton().disabled(result.isEmpty)
            }
            editor($result)
            HStack(spacing: 7) {
                if busy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "info.circle").foregroundStyle(.secondary)
                }
                Text(status).font(.callout).foregroundStyle(.secondary).lineLimit(3)
            }
        }
        .controlSize(.large)
        .padding(20)
        .background { WindowWash() }
        .sheet(isPresented: $setup) {
            AISettingsView {
                setup = false
                status = serviceHint
            }
        }
        .onDisappear { job?.cancel() }
        .task {
            guard !recognized else { return }
            recognized = true
            do {
                let recognized = try await Task.detached(priority: .userInitiated) {
                    try TextReader.read(image)
                }.value
                if Task.isCancelled { return }
                original = recognized
                busy = false
                if recognized.isEmpty {
                    status = "没有识别到文字。可以手动输入，或重新截取更清晰的区域。"
                } else {
                    target = TextReader.suggestedTarget(recognized)
                    status = serviceHint
                    if autoTranslate { start() }
                }
            } catch {
                busy = false
                status = "识别失败：" + error.localizedDescription
            }
        }
    }

    private var serviceHint: String {
        if let config = AIStore.shared.settings, let host = try? config.endpoint().host {
            return "原文可编辑 · 点按 AI 翻译将文字发至 \(host) · \(config.model)"
        }
        return "识别在本机完成。使用 AI 翻译前，请先配置服务。"
    }

    private var languageOptions: some View {
        ForEach(languages, id: \.0) { code, name in Text(name).tag(code) }
    }
    private func editor(_ binding: Binding<String>) -> some View {
        TextEditor(text: binding)
            .font(.system(size: 15))
            .scrollContentBackground(.hidden)
            .padding(12)
            .background(
                Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.secondary.opacity(0.16)))
    }
    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        status = "已复制到剪贴板"
    }
    private func start() {
        if source == target {
            result = original
            status = "原文和目标语言相同"
            return
        }
        guard let config = AIStore.shared.settings else {
            setup = true
            return
        }
        busy = true
        result = ""
        status = "正在使用 \(config.model) 翻译…"
        let from = languages.first { $0.0 == source }?.1 ?? ""
        let to = languages.first { $0.0 == target }?.1 ?? target
        let text = original
        job = Task {
            defer { busy = false }
            do {
                let translation = try await AITranslator.translate(
                    text: text, source: from, target: to, settings: config)
                guard !Task.isCancelled else { return }
                result = translation
                status = "翻译完成 · \(config.model)"
            } catch {
                if !Task.isCancelled { status = "翻译未完成。" + error.localizedDescription }
            }
        }
    }
}
