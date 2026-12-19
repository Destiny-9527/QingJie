import Foundation

func checkFailure(_ expected: TranslationFailure, _ name: String, operation: () throws -> Void) {
    do {
        try operation()
        check(false, name)
    } catch { check((error as? TranslationFailure) == expected, name) }
}

func translationTests() throws {
    let cases = [
        ("https://example.test", "https://example.test/v1/chat/completions"),
        ("https://example.test/v1/", "https://example.test/v1/chat/completions"),
        ("https://example.test/api/chat/completions", "https://example.test/api/chat/completions"),
        ("http://localhost:8080/api/", "http://localhost:8080/api/chat/completions"),
    ]
    for (input, expected) in cases {
        let address = try AISettings(baseURL: input).endpoint()
        check(address.absoluteString == expected, "接口路径 \(input)")
    }
    checkFailure(.address, "禁止在远程 HTTP 上明文发送密钥") {
        _ = try AISettings(baseURL: "http://example.test").endpoint()
    }
    let token = UUID().uuidString
    let input = "Hello, world\n第二行"
    let url = try AISettings(baseURL: cases[0].0).endpoint()
    let request = try AITranslator.request(
        endpoint: url, key: token, model: "test-model", text: input, source: "", target: "简体中文")
    let data = request.httpBody!
    let body = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    let messages = body["messages"] as! [[String: String]]
    check(
        request.httpMethod == "POST" && request.value(forHTTPHeaderField: "Authorization") == "Bearer " + token,
        "仅在请求头使用 Bearer 密钥")
    check(
        body["model"] as? String == "test-model" && messages.count == 2 && messages[1]["content"] == input
            && messages[0]["content"]!.contains("简体中文")
            && !String(decoding: data, as: UTF8.self).contains(token),
        "请求仅包含模型、翻译指令与原文，保留换行")
    let full = Data(#"{"choices":[{"message":{"content":"你好"},"finish_reason":"stop"}]}"#.utf8)
    let output = try AITranslator.parse(full, status: 200)
    check(output == "你好", "标准译文响应")
    for status in [307, 401, 403, 404, 429, 500] {
        checkFailure(.http(status), "HTTP \(status) 只提示状态，不回显接口内容") {
            _ = try AITranslator.parse(Data(token.utf8), status: status)
        }
    }
    checkFailure(.response, "空结果提示") { _ = try AITranslator.parse(Data("{}".utf8), status: 200) }
    checkFailure(.truncated, "截断结果提示") {
        _ = try AITranslator.parse(
            Data(#"{"choices":[{"message":{"content":"译"},"finish_reason":"length"}]}"#.utf8), status: 200)
    }
}

// 使用独立随机标识和一次性测试值，全程不读取应用的真实配置。
func translationIntegration() async throws {
    let domain = "local.qingjie.tests." + UUID().uuidString
    let storage = UserDefaults(suiteName: domain)!
    let store = AIStore(defaults: storage, service: domain)
    defer {
        try? store.clear()
        storage.removePersistentDomain(forName: domain)
    }
    guard let port = ProcessInfo.processInfo.environment["QJ_TEST_PORT"], Int(port) != nil else {
        print("SKIP 请用 ./build.sh test --integration 启动本地模拟服务")
        return
    }
    var settings = AISettings(baseURL: "http://127.0.0.1:\(port)/v1", model: "test-model")
    let key = UUID().uuidString
    try store.save(settings, key: key)
    let endpoint = try settings.endpoint()
    let saved = try store.apiKey(for: endpoint)
    check(key == saved && store.settings == settings, "隔离钥匙串回读")
    let preferences = String(decoding: storage.data(forKey: domain)!, as: UTF8.self)
    check(!preferences.contains(key), "偏好设置不保存密钥")
    settings.model = "local-model"
    try store.save(settings, key: "")
    check(store.settings?.model == settings.model, "更换模型时沿用同一地址的密钥")
    let other = AISettings(baseURL: "https://example.test")
    checkFailure(.noKey, "变更地址后禁止带出旧密钥") { try store.save(other, key: "") }
    checkFailure(.noKey, "钥匙串按地址校验") { _ = try store.apiKey(for: other.endpoint()) }
    let translated = try await AITranslator.translate(
        text: "Good morning.", source: "英语", target: "简体中文",
        settings: settings, store: store)
    check(translated == "早上好。", "本地模拟接口完成翻译")
    do {
        _ = try await AITranslator.translate(
            text: "Redirect", source: "", target: "简体中文", settings: settings, store: store)
        check(false, "重定向阻止")
    } catch { check((error as? TranslationFailure) == .http(307), "阻止重定向转发密钥及原文") }
    try store.clear()
    checkFailure(.noKey, "清理临时钥匙串记录") { _ = try store.apiKey(for: endpoint) }
}
