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
    public var pausedDuration: TimeInterval?

    public init(id: UUID = UUID(), startedAt: Date, endedAt: Date, pausedDuration: TimeInterval? = nil) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.pausedDuration = pausedDuration
    }

    public var duration: TimeInterval {
        max(0, endedAt.timeIntervalSince(startedAt) - (pausedDuration ?? 0))
    }
}

public struct TodoDoneStats: Equatable {
    public var total: Int
    public var today: Int
    public var week: Int
    public var month: Int

    public init(total: Int, today: Int, week: Int, month: Int) {
        self.total = total
        self.today = today
        self.week = week
        self.month = month
    }
}

public enum TodoStats {
    public static func doneStats(todos: [Todo], now: Date = Date(), calendar: Calendar = .current) -> TodoDoneStats {
        var total = 0
        var today = 0
        var week = 0
        var month = 0
        for todo in todos where todo.isDone {
            guard let done = todo.completedAt else { continue }
            total += 1
            if calendar.isDate(done, inSameDayAs: now) { today += 1 }
            if calendar.isDate(done, equalTo: now, toGranularity: .weekOfYear) { week += 1 }
            if calendar.isDate(done, equalTo: now, toGranularity: .month) { month += 1 }
        }
        return TodoDoneStats(total: total, today: today, week: week, month: month)
    }

    public static func completed(_ todos: [Todo]) -> [Todo] {
        todos
            .filter { $0.isDone && $0.completedAt != nil }
            .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
    }

    public static func last7DoneCounts(todos: [Todo], now: Date = Date(), calendar: Calendar = .current) -> [Int] {
        let today = calendar.startOfDay(for: now)
        return (0..<7).reversed().map { offset in
            let day = calendar.date(byAdding: .day, value: -offset, to: today) ?? today
            return todos.filter { todo in
                guard let done = todo.completedAt else { return false }
                return calendar.isDate(done, inSameDayAs: day)
            }.count
        }
    }
}
