import Foundation

public enum AppPaths {
    public static var supportDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BarGoals", isDirectory: true)
    }
    public static var dataFile: URL { supportDir.appendingPathComponent("data.json") }
    public static var configFile: URL { supportDir.appendingPathComponent("config.json") }
    public static var stateFile: URL { supportDir.appendingPathComponent("state.json") }
    public static var reportsDir: URL { supportDir.appendingPathComponent("reports", isDirectory: true) }
    public static var mirrorsDir: URL { supportDir.appendingPathComponent("mirrors", isDirectory: true) }
    public static var promptFile: URL { supportDir.appendingPathComponent("prompt.md") }
    public static var assistantChatFile: URL { supportDir.appendingPathComponent("assistant.json") }
    public static var imagesDir: URL { supportDir.appendingPathComponent("images", isDirectory: true) }
    public static var profileFile: URL { supportDir.appendingPathComponent("profile.md") }
}

public struct AppConfig: Codable, Equatable, Sendable {
    public var repo: String = ""
    public var branch: String = "main"
    public var notesPath: String = ""
    public var githubToken: String = ""
    public var inspectHour: Int = 22
    public var inspectMinute: Int = 30
    public var llmBaseURL: String = "https://api.deepseek.com"
    public var llmModel: String = "deepseek-flash"
    public var llmAPIKey: String = ""
    public var maxFileExcerpts: Int = 12
    public var excerptLines: Int = 30
    public var lookbackDays: Int = 1

    public init() {}

    public var isInspectionConfigured: Bool {
        !repo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !llmAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    enum CodingKeys: String, CodingKey {
        case repo, branch, notesPath, githubToken, inspectHour, inspectMinute
        case llmBaseURL, llmModel, llmAPIKey, maxFileExcerpts, excerptLines, lookbackDays
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppConfig()
        repo = try c.decodeIfPresent(String.self, forKey: .repo) ?? d.repo
        branch = try c.decodeIfPresent(String.self, forKey: .branch) ?? d.branch
        notesPath = try c.decodeIfPresent(String.self, forKey: .notesPath) ?? d.notesPath
        githubToken = try c.decodeIfPresent(String.self, forKey: .githubToken) ?? d.githubToken
        inspectHour = Self.flexibleInt(c, .inspectHour, fallback: d.inspectHour)
        inspectMinute = Self.flexibleInt(c, .inspectMinute, fallback: d.inspectMinute)
        llmBaseURL = try c.decodeIfPresent(String.self, forKey: .llmBaseURL) ?? d.llmBaseURL
        llmModel = try c.decodeIfPresent(String.self, forKey: .llmModel) ?? d.llmModel
        llmAPIKey = try c.decodeIfPresent(String.self, forKey: .llmAPIKey) ?? d.llmAPIKey
        maxFileExcerpts = Self.flexibleInt(c, .maxFileExcerpts, fallback: d.maxFileExcerpts)
        excerptLines = Self.flexibleInt(c, .excerptLines, fallback: d.excerptLines)
        lookbackDays = Self.flexibleInt(c, .lookbackDays, fallback: d.lookbackDays)
    }

    private static func flexibleInt(
        _ c: KeyedDecodingContainer<CodingKeys>,
        _ key: CodingKeys,
        fallback: Int
    ) -> Int {
        if let v = try? c.decodeIfPresent(Int.self, forKey: key) { return v }
        if let d = try? c.decodeIfPresent(Double.self, forKey: key), d.isFinite,
           d >= Double(Int.min), d <= Double(Int.max) {
            return Int(d)
        }
        if let s = try? c.decodeIfPresent(String.self, forKey: key),
           let v = Int(s.trimmingCharacters(in: .whitespaces)) {
            return v
        }
        return fallback
    }
}

public enum ConfigStore {
    public static func load(from url: URL = AppPaths.configFile) -> AppConfig {
        (try? loadChecked(from: url)) ?? AppConfig()
    }

    /// 仅文件不存在时返回默认配置；文件存在但读取/解析失败时抛错，绝不伪装成全空配置清空密钥。
    public static func loadChecked(from url: URL = AppPaths.configFile) throws -> AppConfig {
        guard FileManager.default.fileExists(atPath: url.path) else { return AppConfig() }
        let data = try Data(contentsOf: url)
        let config = try JSONDecoder().decode(AppConfig.self, from: data)
        ensurePrivatePermissions(url)
        return config
    }

    public static func save(_ config: AppConfig, to url: URL = AppPaths.configFile) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(config)
        // 先在临时文件上设好 0600 再 rename 原子替换，消除 0644 暴露窗口与 chmod 失败静默
        let tmp = dir.appendingPathComponent(".config-\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try data.write(to: tmp)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmp.path)
        guard rename(tmp.path, url.path) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }

    private static func ensurePrivatePermissions(_ url: URL) {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let posix = attrs[.posixPermissions] as? NSNumber,
              posix.intValue & 0o077 != 0 else { return }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

public struct RuntimeState: Codable, Equatable, Sendable {
    public var lastCheckedSHA: String?
    public var lastInspectionAt: Date?
    public var lastImportAt: Date?
    public var lastInspectionAttemptAt: Date?
    public var inspectionFailureCount: Int?

    public init(
        lastCheckedSHA: String? = nil,
        lastInspectionAt: Date? = nil,
        lastImportAt: Date? = nil,
        lastInspectionAttemptAt: Date? = nil,
        inspectionFailureCount: Int? = nil
    ) {
        self.lastCheckedSHA = lastCheckedSHA
        self.lastInspectionAt = lastInspectionAt
        self.lastImportAt = lastImportAt
        self.lastInspectionAttemptAt = lastInspectionAttemptAt
        self.inspectionFailureCount = inspectionFailureCount
    }
}

public enum StateStore {
    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    public static func load(from url: URL = AppPaths.stateFile) -> RuntimeState {
        guard let data = try? Data(contentsOf: url),
              let state = try? decoder.decode(RuntimeState.self, from: data) else {
            return RuntimeState()
        }
        return state
    }

    public static func save(_ state: RuntimeState, to url: URL = AppPaths.stateFile) throws {
        try CrossProcessLock.withLock(for: url) {
            try writeLocked(state, to: url)
        }
    }

    /// 锁内基于磁盘最新 state 做字段级合并写回，避免只改一个字段的进程覆盖其他字段。
    public static func update(to url: URL = AppPaths.stateFile, _ mutate: (inout RuntimeState) -> Void) throws -> RuntimeState {
        try CrossProcessLock.withLock(for: url) {
            var current = load(from: url)
            mutate(&current)
            try writeLocked(current, to: url)
            return current
        }
    }

    private static func writeLocked(_ state: RuntimeState, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try encoder.encode(state).write(to: url, options: .atomic)
    }
}
