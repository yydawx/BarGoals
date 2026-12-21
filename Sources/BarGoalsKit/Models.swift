import Foundation

public struct Todo: Identifiable, Codable, Equatable, Hashable {
    public var id: UUID
    public var title: String
    public var isDone: Bool
    public var createdAt: Date
    public var completedAt: Date?

    public init(
        id: UUID = UUID(),
        title: String,
        isDone: Bool = false,
        createdAt: Date = Date(),
        completedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.isDone = isDone
        self.createdAt = createdAt
        self.completedAt = completedAt
    }
}

public struct Goal: Identifiable, Codable, Equatable, Hashable {
    public var id: UUID
    public var title: String
    public var deadline: Date?
    public var progress: Double
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        deadline: Date? = nil,
        progress: Double = 0,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.deadline = deadline
        self.progress = progress
        self.createdAt = createdAt
    }
}

public struct TodoGroups: Equatable {
    /// 未完成的待办（含往日顺延下来的），按创建时间升序。
    public let active: [Todo]
    /// 今天完成的待办（更早完成的仅保留在数据里，不再展示）。
    public let doneToday: [Todo]

    public init(active: [Todo], doneToday: [Todo]) {
        self.active = active
        self.doneToday = doneToday
    }
}

public struct FocusSession: Identifiable, Codable, Equatable, Hashable {
    public var id: UUID
    public var startedAt: Date
    public var endedAt: Date

    public init(id: UUID = UUID(), startedAt: Date, endedAt: Date) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = endedAt
    }

    public var duration: TimeInterval {
        max(0, endedAt.timeIntervalSince(startedAt))
    }
}
