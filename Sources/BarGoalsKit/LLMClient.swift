import Foundation

public protocol LLMCompleting {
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

    public var errorDescription: String? {
        switch self {
        case .notConfigured: return "DeepSeek 未配置：请在设置里填写 API Key"
        case .badURL(let s): return "LLM 地址无效：\(s)"
        case .http(let code, let body): return "DeepSeek 请求失败（HTTP \(code)）：\(body.prefix(200))"
        case .emptyResponse: return "DeepSeek 返回为空"
        case .invalidResponse(let m): return "DeepSeek 响应异常：\(m)"
        }
    }
}

public struct DeepSeekClient: LLMCompleting {
    public let baseURL: String
    public let apiKey: String
    public let model: String
    private let session: URLSession

    public init(baseURL: String, apiKey: String, model: String, session: URLSession? = nil) {
        self.baseURL = baseURL
        self.apiKey = apiKey
        self.model = model
        if let session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 180
            self.session = URLSession(configuration: cfg)
        }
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
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw LLMError.notConfigured }
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmedBase.isEmpty, let url = URL(string: trimmedBase + "/chat/completions") else {
            throw LLMError.badURL(baseURL)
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
        ]
        if jsonMode {
            body["response_format"] = ["type": "json_object"]
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw LLMError.invalidResponse("无 HTTP 响应")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw LLMError.http(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }

        struct Resp: Decodable {
            struct Choice: Decodable {
                struct Msg: Decodable { var content: String? }
                var message: Msg?
            }
            var choices: [Choice]?
        }
        let resp: Resp
        do {
            resp = try JSONDecoder().decode(Resp.self, from: data)
        } catch {
            throw LLMError.invalidResponse(String(String(data: data, encoding: .utf8)?.prefix(200) ?? ""))
        }
        guard let content = resp.choices?.first?.message?.content,
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw LLMError.emptyResponse
        }
        return content
    }
}
