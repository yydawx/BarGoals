import Foundation
import Combine

@MainActor
public final class Store: ObservableObject {
    @Published public private(set) var todos: [Todo] = []
    @Published public private(set) var goals: [Goal] = []
    @Published public private(set) var roadmap: Roadmap?
    @Published public private(set) var focusSessions: [FocusSession] = []
    @Published public private(set) var focusStart: Date?
    @Published public private(set) var focusPausedElapsed: TimeInterval?

    public let fileURL: URL

    private let calendar: Calendar
    private let now: () -> Date
    private var batchDepth = 0
    private var pendingBatchSave = false

    private struct StoreFile: Codable {
        var todos: [Todo]
        var goals: [Goal]
        var roadmap: Roadmap?
        var focusSessions: [FocusSession]?
        var focusStart: Date?
        var focusPausedElapsed: TimeInterval?
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    nonisolated public static var defaultFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base
            .appendingPathComponent("BarGoals", isDirectory: true)
            .appendingPathComponent("data.json")
    }

    public init(
        fileURL: URL = Store.defaultFileURL,
        calendar: Calendar = .current,
        now: @escaping () -> Date = Date.init
    ) {
        self.fileURL = fileURL
        self.calendar = calendar
        self.now = now
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        load()
    }

    // MARK: - Todos

    public var remainingCount: Int {
        todos.reduce(0) { $0 + ($1.isDone ? 0 : 1) }
    }

    public func todoGroups() -> TodoGroups {
        let reference = now()
        var active: [Todo] = []
        var doneToday: [Todo] = []
        for todo in todos {
            if todo.isDone {
                if let completedAt = todo.completedAt,
                   calendar.isDate(completedAt, inSameDayAs: reference) {
                    doneToday.append(todo)
                }
            } else {
                active.append(todo)
            }
        }
        active.sort { $0.createdAt < $1.createdAt }
        doneToday.sort { ($0.completedAt ?? .distantPast) < ($1.completedAt ?? .distantPast) }
        return TodoGroups(active: active, doneToday: doneToday)
    }

    public func addTodo(title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        todos.append(Todo(title: trimmed, createdAt: now()))
        save()
    }

    public func toggleTodo(id: UUID) {
        guard let index = todos.firstIndex(where: { $0.id == id }) else { return }
        todos[index].isDone.toggle()
        todos[index].completedAt = todos[index].isDone ? now() : nil
        save()
    }

    public func deleteTodo(id: UUID) {
        let before = todos.count
        todos.removeAll { $0.id == id }
        if todos.count != before { save() }
    }

    // MARK: - Goals

    public func sortedGoals() -> [Goal] {
        goals.sorted { a, b in
            switch (a.deadline, b.deadline) {
            case let (x?, y?):
                if x != y { return x < y }
            case (nil, _?):
                return false
            case (_?, nil):
                return true
            default:
                break
            }
            return a.createdAt < b.createdAt
        }
    }

    public func addGoal(title: String, deadline: Date?) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        goals.append(Goal(title: trimmed, deadline: deadline, createdAt: now()))
        save()
    }

    public func setGoalProgress(id: UUID, progress: Double) {
        guard let index = goals.firstIndex(where: { $0.id == id }) else { return }
        let clamped = min(max(progress, 0), 1)
        // 吸附到 5% 步进，避免拖动时百分比抖动
        let snapped = (clamped * 20).rounded() / 20
        guard goals[index].progress != snapped else { return }
        goals[index].progress = snapped
        save()
    }

    public func deleteGoal(id: UUID) {
        let before = goals.count
        goals.removeAll { $0.id == id }
        if goals.count != before { save() }
    }

    public func setGoalDeadline(id: UUID, deadline: Date?) {
        guard let index = goals.firstIndex(where: { $0.id == id }) else { return }
        let normalized = deadline.map { Calendar.current.startOfDay(for: $0) }
        guard goals[index].deadline != normalized else { return }
        goals[index].deadline = normalized
        save()
    }

    // MARK: - Roadmap

    public func setRoadmapItemDone(id: UUID, done: Bool) {
        guard var rm = roadmap else { return }
        for si in rm.stages.indices {
            if let ii = rm.stages[si].items.firstIndex(where: { $0.id == id }) {
                guard rm.stages[si].items[ii].isDone != done else { return }
                rm.stages[si].items[ii].isDone = done
                roadmap = rm
                save()
                return
            }
        }
    }

    public func setRoadmapItemNote(id: UUID, note: String?) {
        guard var rm = roadmap else { return }
        let cleaned = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = (cleaned?.isEmpty ?? true) ? nil : cleaned
        for si in rm.stages.indices {
            if let ii = rm.stages[si].items.firstIndex(where: { $0.id == id }) {
                guard rm.stages[si].items[ii].note != normalized else { return }
                rm.stages[si].items[ii].note = normalized
                roadmap = rm
                save()
                return
            }
        }
    }

    public func addRoadmapItem(stageTitle: String, title: String, note: String? = nil) {
        let stage = stageTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let itemTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stage.isEmpty, !itemTitle.isEmpty else { return }
        let cleanedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        let itemNote = (cleanedNote?.isEmpty ?? true) ? nil : cleanedNote
        if var rm = roadmap {
            if let si = rm.stages.firstIndex(where: { TitleMatch.normalize($0.title) == TitleMatch.normalize(stage) }) {
                rm.stages[si].items.append(RoadmapItem(title: itemTitle, note: itemNote))
            } else {
                rm.stages.append(RoadmapStage(title: stage, items: [RoadmapItem(title: itemTitle, note: itemNote)]))
            }
            roadmap = rm
            save()
        } else {
            roadmap = Roadmap(title: "学习路线", stages: [RoadmapStage(title: stage, items: [RoadmapItem(title: itemTitle, note: itemNote)])])
            save()
        }
    }

    public func deleteRoadmapItem(id: UUID) {
        guard var rm = roadmap else { return }
        for si in rm.stages.indices {
            if let ii = rm.stages[si].items.firstIndex(where: { $0.id == id }) {
                rm.stages[si].items.remove(at: ii)
                roadmap = rm
                save()
                return
            }
        }
    }

    // MARK: - Focus

    public var isFocusRunning: Bool { focusStart != nil && focusPausedElapsed == nil }
    public var isFocusPaused: Bool { focusStart != nil && focusPausedElapsed != nil }

    public func focusElapsed(at date: Date? = nil) -> TimeInterval {
        guard let start = focusStart else { return 0 }
        if let paused = focusPausedElapsed { return paused }
        return max(0, (date ?? now()).timeIntervalSince(start))
    }

    public func startFocus() {
        guard focusStart == nil else { return }
        focusStart = now()
        focusPausedElapsed = nil
        save()
    }

    public func pauseFocus() {
        guard let start = focusStart, focusPausedElapsed == nil else { return }
        focusPausedElapsed = max(0, now().timeIntervalSince(start))
        save()
    }

    public func resumeFocus() {
        guard let paused = focusPausedElapsed else { return }
        focusStart = now().addingTimeInterval(-paused)
        focusPausedElapsed = nil
        save()
    }

    @discardableResult
    public func stopFocus() -> FocusSession? {
        guard let start = focusStart else { return nil }
        let end = focusPausedElapsed.map { start.addingTimeInterval($0) } ?? max(now(), start)
        let elapsed = end.timeIntervalSince(start)
        focusStart = nil
        focusPausedElapsed = nil
        let session = FocusSession(endedAt: end, duration: elapsed)
        focusSessions.append(session)
        save()
        return session
    }

    public func updateFocusSession(id: UUID, endedAt: Date, duration: TimeInterval) {
        guard let index = focusSessions.firstIndex(where: { $0.id == id }) else { return }
        let clamped = max(0, duration)
        guard focusSessions[index].endedAt != endedAt || focusSessions[index].duration != clamped else { return }
        focusSessions[index].endedAt = endedAt
        focusSessions[index].duration = clamped
        save()
    }

    public func deleteFocusSession(id: UUID) {
        let before = focusSessions.count
        focusSessions.removeAll { $0.id == id }
        if focusSessions.count != before { save() }
    }

    public func todayFocusDuration(now reference: Date? = nil) -> TimeInterval {
        let ref = reference ?? now()
        return focusSessions
            .filter { calendar.isDate($0.startedAt, inSameDayAs: ref) }
            .reduce(0) { $0 + $1.duration }
    }

    // MARK: - Import

    @discardableResult
    public func applyImportPlan(_ plan: ImportPlan) -> [String] {
        guard plan.hasChanges else { return plan.summaryLines }

        for g in plan.goalAdds {
            goals.append(Goal(title: g.title, deadline: g.deadline, createdAt: now()))
        }
        for u in plan.goalDeadlineUpdates {
            if let i = goals.firstIndex(where: { $0.id == u.goalID }) {
                goals[i].deadline = u.deadline
            }
        }

        if roadmap == nil && (!plan.stageAdds.isEmpty || plan.roadmapTitleChange != nil) {
            roadmap = Roadmap(title: plan.roadmapTitleChange ?? "学习路线", stages: [])
        }
        if var rm = roadmap {
            var changed = false
            if let t = plan.roadmapTitleChange, !t.isEmpty, rm.title != t {
                rm.title = t
                changed = true
            }
            for st in plan.stageAdds {
                if !rm.stages.contains(where: { TitleMatch.normalize($0.title) == TitleMatch.normalize(st.title) }) {
                    rm.stages.append(RoadmapStage(
                        title: st.title,
                        items: st.items.map { RoadmapItem(title: $0.title, isDone: $0.done, note: $0.note) }
                    ))
                    changed = true
                }
            }
            for it in plan.itemAdds {
                if let si = rm.stages.firstIndex(where: { $0.id == it.stageID }) {
                    rm.stages[si].items.append(RoadmapItem(title: it.title, note: it.note))
                    changed = true
                }
            }
            for update in plan.itemNoteUpdates {
                for si in rm.stages.indices {
                    if let ii = rm.stages[si].items.firstIndex(where: { $0.id == update.itemID }) {
                        if rm.stages[si].items[ii].note != update.note {
                            rm.stages[si].items[ii].note = update.note
                            changed = true
                        }
                        break
                    }
                }
            }
            if changed { roadmap = rm }
        }
        save()
        return plan.summaryLines
    }

    // MARK: - Persistence

    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            save()
            return
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let file = try Self.decoder.decode(StoreFile.self, from: data)
            todos = file.todos
            goals = file.goals
            roadmap = file.roadmap
            focusSessions = file.focusSessions ?? []
            focusStart = file.focusStart
            focusPausedElapsed = file.focusPausedElapsed
        } catch {
            let stamp = Int(Date().timeIntervalSince1970)
            let backup = fileURL
                .deletingLastPathComponent()
                .appendingPathComponent("data.corrupt-\(stamp).json")
            try? FileManager.default.moveItem(at: fileURL, to: backup)
            NSLog("BarGoals: 无法读取数据文件，已另存为 \(backup.path)：\(error)")
        }
    }

    /// 批量修改只落盘一次，避免几十条建议连续写几十次整个数据文件。
    public func performBatch(_ body: () -> Void) {
        batchDepth += 1
        body()
        batchDepth -= 1
        if batchDepth == 0, pendingBatchSave {
            pendingBatchSave = false
            save()
        }
    }

    private func save() {
        if batchDepth > 0 {
            pendingBatchSave = true
            return
        }
        do {
            let data = try Self.encoder.encode(StoreFile(
                todos: todos,
                goals: goals,
                roadmap: roadmap,
                focusSessions: focusSessions.isEmpty ? nil : focusSessions,
                focusStart: focusStart,
                focusPausedElapsed: focusPausedElapsed
            ))
            try data.write(to: fileURL, options: .atomic)
        } catch {
            NSLog("BarGoals: 保存失败：\(error)")
        }
    }
}
