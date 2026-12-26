import Foundation

// MARK: - Roadmap

public struct RoadmapItem: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var isDone: Bool
    public var note: String?

    public init(id: UUID = UUID(), title: String, isDone: Bool = false, note: String? = nil) {
        self.id = id
        self.title = title
        self.isDone = isDone
        self.note = note
    }
}

public struct RoadmapStage: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var items: [RoadmapItem]

    public init(id: UUID = UUID(), title: String, items: [RoadmapItem] = []) {
        self.id = id
        self.title = title
        self.items = items
    }

    public var doneCount: Int { items.filter { $0.isDone }.count }
}

public struct Roadmap: Codable, Equatable, Hashable, Sendable {
    public var title: String
    public var stages: [RoadmapStage]

    public init(title: String, stages: [RoadmapStage] = []) {
        self.title = title
        self.stages = stages
    }
}

// MARK: - Inspection

public struct InspectionMetrics: Codable, Equatable, Sendable {
    public var commits: Int
    public var activeDays: Int
    public var additions: Int
    public var deletions: Int
    public var filesChanged: Int
    public var topPaths: [String]
    public var windowStart: Date?
    public var windowEnd: Date?
    public var firstRun: Bool

    public init(
        commits: Int = 0,
        activeDays: Int = 0,
        additions: Int = 0,
        deletions: Int = 0,
        filesChanged: Int = 0,
        topPaths: [String] = [],
        windowStart: Date? = nil,
        windowEnd: Date? = nil,
        firstRun: Bool = false
    ) {
        self.commits = commits
        self.activeDays = activeDays
        self.additions = additions
        self.deletions = deletions
        self.filesChanged = filesChanged
        self.topPaths = topPaths
        self.windowStart = windowStart
        self.windowEnd = windowEnd
        self.firstRun = firstRun
    }
}

public struct GoalSuggestion: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var goalID: UUID?
    public var goalTitle: String
    public var suggestedProgress: Double
    public var reason: String

    public init(
        id: UUID = UUID(),
        goalID: UUID?,
        goalTitle: String,
        suggestedProgress: Double,
        reason: String
    ) {
        self.id = id
        self.goalID = goalID
        self.goalTitle = goalTitle
        self.suggestedProgress = suggestedProgress
        self.reason = reason
    }
}

public struct RoadmapSuggestion: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var stageTitle: String
    public var itemTitle: String
    public var itemID: UUID?
    public var suggestedDone: Bool
    public var reason: String

    public init(
        id: UUID = UUID(),
        stageTitle: String,
        itemTitle: String,
        itemID: UUID?,
        suggestedDone: Bool,
        reason: String
    ) {
        self.id = id
        self.stageTitle = stageTitle
        self.itemTitle = itemTitle
        self.itemID = itemID
        self.suggestedDone = suggestedDone
        self.reason = reason
    }
}

public enum SuggestionState {
    case pending
    case applied
    case ignored
}

public struct ChatMessage: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var role: String
    public var content: String
    public var imageFile: String?
    public var actions: [AssistantAction]?
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        role: String,
        content: String,
        imageFile: String? = nil,
        actions: [AssistantAction]? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.imageFile = imageFile
        self.actions = actions
        self.createdAt = createdAt
    }
}

public extension ChatMessage {
    /// 本轮对话中尚未处理的建议（已应用或已忽略的不算）。
    var pendingActions: [AssistantAction] {
        (actions ?? []).filter { $0.applied != true && $0.ignored != true }
    }
}

public struct InspectionReport: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var createdAt: Date
    public var summary: String
    public var grade: String
    public var learningComment: String
    public var findings: [String]
    public var metrics: InspectionMetrics
    public var goalSuggestions: [GoalSuggestion]
    public var roadmapSuggestions: [RoadmapSuggestion]
    public var appliedSuggestionIDs: [UUID]?
    public var ignoredSuggestionIDs: [UUID]?
    public var chatHistory: [ChatMessage]?
    public var sourceNote: String?

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        summary: String,
        grade: String,
        learningComment: String,
        findings: [String] = [],
        metrics: InspectionMetrics = InspectionMetrics(),
        goalSuggestions: [GoalSuggestion] = [],
        roadmapSuggestions: [RoadmapSuggestion] = [],
        appliedSuggestionIDs: [UUID]? = nil,
        ignoredSuggestionIDs: [UUID]? = nil,
        chatHistory: [ChatMessage]? = nil,
        sourceNote: String? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.summary = summary
        self.grade = grade
        self.learningComment = learningComment
        self.findings = findings
        self.metrics = metrics
        self.goalSuggestions = goalSuggestions
        self.roadmapSuggestions = roadmapSuggestions
        self.appliedSuggestionIDs = appliedSuggestionIDs
        self.ignoredSuggestionIDs = ignoredSuggestionIDs
        self.chatHistory = chatHistory
        self.sourceNote = sourceNote
    }

    public func state(of suggestionID: UUID) -> SuggestionState {
        if appliedSuggestionIDs?.contains(suggestionID) == true { return .applied }
        if ignoredSuggestionIDs?.contains(suggestionID) == true { return .ignored }
        return .pending
    }

    public var pendingCount: Int {
        goalSuggestions.filter { state(of: $0.id) == .pending }.count
            + roadmapSuggestions.filter { state(of: $0.id) == .pending }.count
    }

    public mutating func markApplied(_ suggestionID: UUID) {
        if appliedSuggestionIDs == nil { appliedSuggestionIDs = [] }
        if appliedSuggestionIDs?.contains(suggestionID) != true {
            appliedSuggestionIDs?.append(suggestionID)
        }
        ignoredSuggestionIDs?.removeAll { $0 == suggestionID }
    }

    public mutating func markIgnored(_ suggestionID: UUID) {
        if ignoredSuggestionIDs == nil { ignoredSuggestionIDs = [] }
        if ignoredSuggestionIDs?.contains(suggestionID) != true {
            ignoredSuggestionIDs?.append(suggestionID)
        }
        appliedSuggestionIDs?.removeAll { $0 == suggestionID }
    }
}

public final class ReportStore {
    public let dir: URL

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

    public init(dir: URL = AppPaths.reportsDir) {
        self.dir = dir
    }

    private func fileURL(for id: UUID) -> URL {
        dir.appendingPathComponent("\(id.uuidString).json")
    }

    private struct ReportHeader: Decodable {
        var id: UUID
        var createdAt: Date
    }

    private func jsonFiles() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { $0.pathExtension == "json" }
    }

    public func save(_ report: InspectionReport) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try Self.encoder.encode(report)
        try data.write(to: fileURL(for: report.id), options: .atomic)
    }

    /// 锁内按 ID 读取磁盘最新报告并合并修改，避免对话并发时基于旧快照整份覆盖。
    @discardableResult
    public func update(id: UUID, _ mutate: (inout InspectionReport) -> Void) throws -> InspectionReport? {
        let url = fileURL(for: id)
        return try CrossProcessLock.withLock(for: url) {
            guard let data = try? Data(contentsOf: url),
                  var report = try? Self.decoder.decode(InspectionReport.self, from: data) else { return nil }
            mutate(&report)
            try save(report)
            return report
        }
    }

    public func all() -> [InspectionReport] {
        jsonFiles()
            .compactMap { url -> InspectionReport? in
                guard let data = try? Data(contentsOf: url) else { return nil }
                if let report = try? Self.decoder.decode(InspectionReport.self, from: data) {
                    return report
                }
                NSLog("BarGoals: 跳过无法解码的报告 \(url.lastPathComponent)")
                return nil
            }
            .sorted { $0.createdAt > $1.createdAt }
    }

    public func latest() -> InspectionReport? {
        recent(limit: 1).first
    }

    /// 按时间倒序只完整解码最近 limit 份报告，其余仅读轻量头字段排序。
    public func recent(limit: Int) -> [InspectionReport] {
        let candidates: [(url: URL, createdAt: Date)] = jsonFiles().compactMap { url in
            guard let data = try? Data(contentsOf: url) else { return nil }
            if let header = try? Self.decoder.decode(ReportHeader.self, from: data) {
                return (url, header.createdAt)
            }
            let mtime = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
            return (url, mtime ?? .distantPast)
        }
        let ordered = candidates.sorted { $0.createdAt > $1.createdAt }.prefix(max(0, limit))
        return ordered.compactMap { item -> InspectionReport? in
            guard let data = try? Data(contentsOf: item.url) else { return nil }
            return try? Self.decoder.decode(InspectionReport.self, from: data)
        }
    }

    public func prune(keep: Int = 20) {
        let candidates: [(url: URL, date: Date)] = jsonFiles().map { url in
            if let data = try? Data(contentsOf: url),
               let header = try? Self.decoder.decode(ReportHeader.self, from: data) {
                return (url, header.createdAt)
            }
            let mtime = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
            return (url, mtime ?? .distantPast)
        }
        let ordered = candidates.sorted { $0.date > $1.date }
        for item in ordered.dropFirst(max(0, keep)) {
            try? FileManager.default.removeItem(at: item.url)
        }
    }
}
