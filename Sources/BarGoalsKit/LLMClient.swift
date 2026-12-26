import Foundation

public protocol LLMCompleting: Sendable {
    func complete(system: String, user: String, jsonMode: Bool) async throws -> String
    func complete(
        system: String,
        user: String,
        imageData: Data?,
        imageMime: String,
        jsonMode: Bool
    ) async throws -> String
}

public extension LLMCompleting {
    func complete(
        system: String,
        user: String,
        imageData: Data?,
        imageMime: String,
        jsonMode: Bool
    ) async throws -> String {
        try await complete(system: system, user: user, jsonMode: jsonMode)
    }
}

public enum LLMError: LocalizedError {
    case notConfigured
    case badURL(String)
    case http(Int, String)
    case emptyResponse
    case invalidResponse(String)
    case outputLimit
    case contentFiltered(String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured: return "DeepSeek 未配置：请在设置里填写 API Key"
        case .badURL(let s): return "LLM 地址无效：\(s)"
        case .http(let code, let body): return "DeepSeek 请求失败（HTTP \(code)）：\(body.prefix(200))"
        case .emptyResponse: return "DeepSeek 返回为空"
        case .invalidResponse(let m): return "DeepSeek 响应异常：\(m)"
        case .outputLimit: return "模型输出被截断或对话超出上下文长度（finish_reason=length），请减少历史对话或精简输入后重试"
        case .contentFiltered(let m): return "内容触发安全审核（\(m.prefix(120))），请调整输入或图片后重试"
        }
    }
}

public struct DeepSeekClient: LLMCompleting, Sendable {
    private static let sharedSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 180
        cfg.timeoutIntervalForResource = 600
        return URLSession(configuration: cfg)
    }()

    public let baseURL: String
    public let apiKey: String
    public let model: String
    private let session: URLSession

    public init(baseURL: String, apiKey: String, model: String, session: URLSession? = nil) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        self.session = session ?? Self.sharedSession
    }

    public init(config: AppConfig) {
        self.init(baseURL: config.llmBaseURL, apiKey: config.llmAPIKey, model: config.llmModel)
    }

    public func complete(system: String, user: String, jsonMode: Bool) async throws -> String {
        try await complete(system: system, user: user, imageData: nil, imageMime: "image/png", jsonMode: jsonMode)
    }

    public func complete(
        system: String,
        user: String,
        imageData: Data?,
        imageMime: String,
        jsonMode: Bool
    ) async throws -> String {
        try await complete(
            system: system,
            user: user,
            imageData: imageData,
            imageMime: imageMime,
            jsonMode: jsonMode,
            maxTokens: 8192,
            thinking: false
        )
    }

    public func complete(
        system: String,
        user: String,
        imageData: Data?,
        imageMime: String,
        jsonMode: Bool,
        maxTokens: Int,
        thinking: Bool
    ) async throws -> String {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw LLMError.notConfigured }
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let fullString = trimmedBase.hasSuffix("/chat/completions")
            ? trimmedBase
            : trimmedBase + "/chat/completions"
        guard !trimmedBase.isEmpty,
              let url = URL(string: fullString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(), !host.isEmpty else {
            throw LLMError.badURL(baseURL)
        }
        if scheme != "https" && host != "localhost" && host != "127.0.0.1" && host != "::1" {
            throw LLMError.badURL("非本地地址请使用 https：\(baseURL)")
        }

        var messages: [[String: Any]] = []
        if !system.isEmpty {
            messages.append(["role": "system", "content": system])
        }
        if let imageData {
            let dataURL = "data:\(imageMime);base64,\(imageData.base64EncodedString())"
            let content: [[String: Any]] = [
                ["type": "text", "text": user],
                ["type": "image_url", "image_url": ["url": dataURL]],
            ]
            messages.append(["role": "user", "content": content])
        } else {
            messages.append(["role": "user", "content": user])
        }

        var body: [String: Any] = [
            "model": model,
            "messages": messages,
            "temperature": 0.2,
            "stream": false,
            "max_tokens": maxTokens,
            // DeepSeek 默认开启 thinking 且 thinking 下忽略 temperature；结构化任务显式关闭以保证格式与低随机性
            "thinking": ["type": thinking ? "enabled" : "disabled"],
        ]
        if jsonMode {
            body["response_format"] = ["type": "json_object"]
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        var attempt = 0
        while true {
            attempt += 1
            do {
                let (data, response) = try await session.data(for: req)
                guard let http = response as? HTTPURLResponse else {
                    throw LLMError.invalidResponse("无 HTTP 响应")
                }
                guard (200..<300).contains(http.statusCode) else {
                    let bodyText = String(data: data, encoding: .utf8) ?? ""
                    if attempt < 2, http.statusCode == 429 || (500..<600).contains(http.statusCode) {
                        let retryAfter = http.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init) ?? 2.0
                        try await Task.sleep(for: .seconds(min(max(retryAfter, 0.5), 15)))
                        continue
                    }
                    throw LLMError.http(http.statusCode, bodyText)
                }
                return try Self.parseContent(from: data, jsonMode: jsonMode)
            } catch let e as URLError where attempt < 2 && Self.isTransientURLError(e) {
                try await Task.sleep(for: .seconds(2))
                continue
            }
        }
    }

    private static func isTransientURLError(_ e: URLError) -> Bool {
        [.timedOut, .networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost, .dnsLookupFailed].contains(e.code)
    }

    static func parseContent(from data: Data, jsonMode: Bool) throws -> String {
        struct Resp: Decodable {
            struct Choice: Decodable {
                struct Msg: Decodable {
                    var content: String?
                    var refusal: String?
                }
                var finishReason: String?
                var message: Msg?

                enum CodingKeys: String, CodingKey {
                    case finishReason = "finish_reason"
                    case message
                }
            }
            var choices: [Choice]?
        }
        let resp: Resp
        do {
            resp = try JSONDecoder().decode(Resp.self, from: data)
        } catch {
            throw LLMError.invalidResponse(String(String(data: data, encoding: .utf8)?.prefix(200) ?? ""))
        }
        guard let choice = resp.choices?.first else {
            throw LLMError.invalidResponse("响应缺少 choices")
        }
        if let refusal = choice.message?.refusal, !refusal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw LLMError.contentFiltered(refusal)
        }
        switch choice.finishReason {
        case "length":
            throw LLMError.outputLimit
        case "content_filter":
            throw LLMError.contentFiltered("content_filter")
        case "insufficient_system_resource":
            throw LLMError.http(503, "推理资源暂时不足，请稍后重试")
        case "aborted":
            throw LLMError.invalidResponse("模型生成被中止（aborted）")
        default:
            break
        }
        guard let content = choice.message?.content else {
            throw LLMError.emptyResponse
        }
        let nonEmpty = !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard nonEmpty else {
            if jsonMode {
                throw LLMError.invalidResponse("模型未返回有效 JSON（内容为空或全空格；JSON 模式下非 JSON 输出会被服务端替换为空格，请检查 prompt.md 或重试）")
            }
            throw LLMError.emptyResponse
        }
        return content
    }
}
