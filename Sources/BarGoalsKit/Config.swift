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

public struct AppConfig: Codable, Equatable {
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
        inspectHour = try c.decodeIfPresent(Int.self, forKey: .inspectHour) ?? d.inspectHour
        inspectMinute = try c.decodeIfPresent(Int.self, forKey: .inspectMinute) ?? d.inspectMinute
        llmBaseURL = try c.decodeIfPresent(String.self, forKey: .llmBaseURL) ?? d.llmBaseURL
        llmModel = try c.decodeIfPresent(String.self, forKey: .llmModel) ?? d.llmModel
        llmAPIKey = try c.decodeIfPresent(String.self, forKey: .llmAPIKey) ?? d.llmAPIKey
        maxFileExcerpts = try c.decodeIfPresent(Int.self, forKey: .maxFileExcerpts) ?? d.maxFileExcerpts
        excerptLines = try c.decodeIfPresent(Int.self, forKey: .excerptLines) ?? d.excerptLines
        lookbackDays = try c.decodeIfPresent(Int.self, forKey: .lookbackDays) ?? d.lookbackDays
    }
}

public enum ConfigStore {
    public static func load(from url: URL = AppPaths.configFile) -> AppConfig {
        guard let data = try? Data(contentsOf: url),
              let config = try? JSONDecoder().decode(AppConfig.self, from: data) else {
            return AppConfig()
        }
        return config
    }

    public static func save(_ config: AppConfig, to url: URL = AppPaths.configFile) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(config).write(to: url, options: .atomic)
        // 配置里有 API key / GitHub token
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

public struct RuntimeState: Codable, Equatable {
    public var lastCheckedSHA: String?
    public var lastInspectionAt: Date?
    public var lastImportAt: Date?

    public init(lastCheckedSHA: String? = nil, lastInspectionAt: Date? = nil, lastImportAt: Date? = nil) {
        self.lastCheckedSHA = lastCheckedSHA
        self.lastInspectionAt = lastInspectionAt
        self.lastImportAt = lastImportAt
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

    public static func save(_ state: RuntimeState, to url: URL = AppPaths.stateFile) {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try encoder.encode(state).write(to: url, options: .atomic)
        } catch {
            NSLog("BarGoals: StateStore 保存失败：\(error)")
        }
    }
}
