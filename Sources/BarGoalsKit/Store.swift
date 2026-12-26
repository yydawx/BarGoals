import Foundation
import Combine

private let storeISOFrac = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

@MainActor
public final class Store: ObservableObject {
    @Published public private(set) var todos: [Todo] = []
    @Published public private(set) var goals: [Goal] = []
    @Published public private(set) var roadmap: Roadmap?
    @Published public private(set) var focusSessions: [FocusSession] = []
    @Published public private(set) var focusStart: Date?
    @Published public private(set) var focusPausedElapsed: TimeInterval?
    @Published public private(set) var lastSaveError: String?

    public let fileURL: URL

    private let calendar: Calendar
    private let now: () -> Date
    private var batchDepth = 0
    private var pendingBatchSave = false
    private var canSave = true
    private var externalLockHeld = false
    private var baseline: StoreFile?
    private var lastDiskMTime: Date?

    private struct StoreFile: Codable, Equatable {
        var todos: [Todo]
        var goals: [Goal]
        var roadmap: Roadmap?
        var focusSessions: [FocusSession]?
        var focusStart: Date?
        var focusPausedElapsed: TimeInterval?

        enum CodingKeys: String, CodingKey {
            case todos, goals, roadmap, focusSessions, focusStart, focusPausedElapsed
        }

        init(
            todos: [Todo],
            goals: [Goal],
            roadmap: Roadmap?,
            focusSessions: [FocusSession]?,
            focusStart: Date?,
            focusPausedElapsed: TimeInterval?
        ) {
            self.todos = todos
            self.goals = goals
            self.roadmap = roadmap
            self.focusSessions = focusSessions
            self.focusStart = focusStart
            self.focusPausedElapsed = focusPausedElapsed
        }

        private struct Lossy<T: Decodable>: Decodable {
            let value: T?
            init(from decoder: Decoder) throws { value = try? T(from: decoder) }
        }

        private static func lossyArray<T: Decodable>(
            _ c: KeyedDecodingContainer<CodingKeys>,
            _ key: CodingKeys
        ) -> [T]? {
            guard let wrapped = try? c.decodeIfPresent([Lossy<T>].self, forKey: key) else { return nil }
            let values = wrapped.compactMap(\.value)
            if values.count != wrapped.count {
                NSLog("BarGoals: 跳过 \(wrapped.count - values.count) 条无法解码的记录（\(key.stringValue)）")
            }
            return values
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            todos = Self.lossyArray(c, .todos) ?? []
            goals = Self.lossyArray(c, .goals) ?? []
            roadmap = (try? c.decodeIfPresent(Roadmap.self, forKey: .roadmap)) ?? nil
            focusSessions = Self.lossyArray(c, .focusSessions)
            focusStart = try c.decodeIfPresent(Date.self, forKey: .focusStart)
            focusPausedElapsed = try c.decodeIfPresent(TimeInterval.self, forKey: .focusPausedElapsed)
        }
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(storeISOFrac.format(date))
        }
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            if let date = try? Date(string, strategy: storeISOFrac) {
                return date
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "无法解析日期：\(string)")
        }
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

    @discardableResult
    public func setGoalProgress(id: UUID, progress: Double) -> Bool {
        guard let index = goals.firstIndex(where: { $0.id == id }), progress.isFinite else { return false }
        let clamped = min(max(progress, 0), 1)
        // 吸附到 5% 步进，避免拖动时百分比抖动
        let snapped = (clamped * 20).rounded() / 20
        guard goals[index].progress != snapped else { return true }
        goals[index].progress = snapped
        save()
        return true
    }

    public func deleteGoal(id: UUID) {
        let before = goals.count
        goals.removeAll { $0.id == id }
        if goals.count != before { save() }
    }

    public func setGoalDeadline(id: UUID, deadline: Date?) {
        guard let index = goals.firstIndex(where: { $0.id == id }) else { return }
        let normalized = deadline.map { self.calendar.startOfDay(for: $0) }
        guard goals[index].deadline != normalized else { return }
        goals[index].deadline = normalized
        save()
    }

    // MARK: - Roadmap

    @discardableResult
    public func setRoadmapItemDone(id: UUID, done: Bool) -> Bool {
        guard var rm = roadmap else { return false }
        for si in rm.stages.indices {
            if let ii = rm.stages[si].items.firstIndex(where: { $0.id == id }) {
                guard rm.stages[si].items[ii].isDone != done else { return true }
                rm.stages[si].items[ii].isDone = done
                roadmap = rm
                save()
                return true
            }
        }
        return false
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
        let roadmapBefore = roadmap
        var applied = ImportPlan()
        var changed = false

        for g in plan.goalAdds {
            guard !goals.contains(where: { TitleMatch.normalize($0.title) == TitleMatch.normalize(g.title) }),
                  !applied.goalAdds.contains(where: { TitleMatch.normalize($0.title) == TitleMatch.normalize(g.title) })
            else { continue }
            goals.append(Goal(title: g.title, deadline: g.deadline, createdAt: now()))
            applied.goalAdds.append(g)
            changed = true
        }
        for u in plan.goalDeadlineUpdates {
            if let i = goals.firstIndex(where: { $0.id == u.goalID }), goals[i].deadline != u.deadline {
                goals[i].deadline = u.deadline
                applied.goalDeadlineUpdates.append(u)
                changed = true
            }
        }

        if roadmap == nil && (!plan.stageAdds.isEmpty || plan.roadmapTitleChange != nil) {
            roadmap = Roadmap(title: "学习路线", stages: [])
        }
        if var rm = roadmap {
            if let t = plan.roadmapTitleChange, !t.isEmpty, rm.title != t {
                rm.title = t
                applied.roadmapTitleChange = t
                changed = true
            }
            for st in plan.stageAdds {
                if let si = rm.stages.firstIndex(where: { TitleMatch.normalize($0.title) == TitleMatch.normalize(st.title) }) {
                    for item in st.items {
                        guard !rm.stages[si].items.contains(where: { TitleMatch.normalize($0.title) == TitleMatch.normalize(item.title) }) else { continue }
                        rm.stages[si].items.append(RoadmapItem(title: item.title, isDone: item.done, note: item.note))
                        applied.itemAdds.append(ImportItemAdd(
                            stageID: rm.stages[si].id,
                            stageTitle: rm.stages[si].title,
                            title: item.title,
                            note: item.note
                        ))
                        changed = true
                    }
                } else {
                    var items: [ImportItemDraft] = []
                    for item in st.items where !items.contains(where: { TitleMatch.normalize($0.title) == TitleMatch.normalize(item.title) }) {
                        items.append(item)
                    }
                    rm.stages.append(RoadmapStage(
                        title: st.title,
                        items: items.map { RoadmapItem(title: $0.title, isDone: $0.done, note: $0.note) }
                    ))
                    applied.stageAdds.append(ImportStageDraft(title: st.title, items: items))
                    changed = true
                }
            }
            for it in plan.itemAdds {
                let si = rm.stages.firstIndex(where: { $0.id == it.stageID })
                    ?? rm.stages.firstIndex(where: { TitleMatch.normalize($0.title) == TitleMatch.normalize(it.stageTitle) })
                guard let si, !rm.stages[si].items.contains(where: { TitleMatch.normalize($0.title) == TitleMatch.normalize(it.title) }) else { continue }
                rm.stages[si].items.append(RoadmapItem(title: it.title, note: it.note))
                applied.itemAdds.append(ImportItemAdd(
                    stageID: rm.stages[si].id,
                    stageTitle: rm.stages[si].title,
                    title: it.title,
                    note: it.note
                ))
                changed = true
            }
            for update in plan.itemNoteUpdates {
                for si in rm.stages.indices {
                    if let ii = rm.stages[si].items.firstIndex(where: { $0.id == update.itemID }) {
                        if rm.stages[si].items[ii].note != update.note {
                            rm.stages[si].items[ii].note = update.note
                            applied.itemNoteUpdates.append(update)
                            changed = true
                        }
                        break
                    }
                }
            }
            if changed { roadmap = rm }
        }
        if changed { save() }
        return ImportMerger.summaryLines(for: applied, roadmapBefore: roadmapBefore)
    }

    // MARK: - Persistence

    private func apply(_ file: StoreFile) {
        todos = file.todos
        goals = file.goals
        roadmap = file.roadmap
        focusSessions = file.focusSessions ?? []
        focusStart = file.focusStart
        focusPausedElapsed = file.focusPausedElapsed
        baseline = file
    }

    private func currentSnapshot() -> StoreFile {
        StoreFile(
            todos: todos,
            goals: goals,
            roadmap: roadmap,
            focusSessions: focusSessions.isEmpty ? nil : focusSessions,
            focusStart: focusStart,
            focusPausedElapsed: focusPausedElapsed
        )
    }

    private func diskMTime() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: fileURL.path))?[.modificationDate] as? Date
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            baseline = currentSnapshot()
            lastDiskMTime = nil
            return
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let file = try Self.decoder.decode(StoreFile.self, from: data)
            apply(file)
            lastDiskMTime = diskMTime()
            canSave = true
        } catch {
            let stamp = Int(Date().timeIntervalSince1970 * 1000)
            let suffix = UUID().uuidString.prefix(8)
            let backup = fileURL
                .deletingLastPathComponent()
                .appendingPathComponent("data.corrupt-\(stamp)-\(suffix).json")
            do {
                try FileManager.default.moveItem(at: fileURL, to: backup)
                canSave = true
                baseline = currentSnapshot()
                lastDiskMTime = nil
                lastSaveError = "数据文件损坏已备份到 \(backup.lastPathComponent)，当前从空数据开始"
            } catch {
                // 备份失败时禁止覆盖原文件，避免把仅有的一份数据冲掉
                canSave = false
                lastSaveError = "数据文件损坏且备份失败，已停止写盘保护原文件：\(error.localizedDescription)"
            }
            NSLog("BarGoals: 无法读取数据文件：\(error)")
        }
    }

    /// 外部进程（如 CLI）改动过 data.json 时重载；仅磁盘 mtime 变化才读盘解码。
    public func reloadFromDiskIfChanged() {
        guard batchDepth == 0 else { return }
        CrossProcessLock.withLock(for: fileURL) {
            let mtime = diskMTime()
            guard mtime != lastDiskMTime else { return }
            guard let mtime, let data = try? Data(contentsOf: fileURL),
                  let file = try? Self.decoder.decode(StoreFile.self, from: data) else { return }
            apply(file)
            lastDiskMTime = mtime
            canSave = true
        }
    }

    /// CLI 等跨进程写者专用：持跨进程锁、基于磁盘最新数据在内存批处理后一次原子写回。
    public static func updateOnDisk(
        at url: URL = Store.defaultFileURL,
        calendar: Calendar = .current,
        now: @escaping () -> Date = Date.init,
        _ body: (Store) -> Void
    ) {
        CrossProcessLock.withLock(for: url) {
            let store = Store(fileURL: url, calendar: calendar, now: now)
            store.externalLockHeld = true
            defer { store.externalLockHeld = false }
            store.performBatch { body(store) }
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
        if externalLockHeld {
            writeToDisk()
        } else {
            CrossProcessLock.withLock(for: fileURL) { writeToDisk() }
        }
    }

    private func writeToDisk() {
        guard canSave else { return }
        do {
            // 用文件 mtime 判断外部进程是否在锁内改写过磁盘，避免日期序列化精度差异造成误判
            if let base = baseline,
               diskMTime() != lastDiskMTime,
               let diskData = try? Data(contentsOf: fileURL),
               let diskFile = try? Self.decoder.decode(StoreFile.self, from: diskData) {
                apply(mergeStoreFiles(base: base, disk: diskFile, memory: currentSnapshot()))
            }
            let data = try Self.encoder.encode(currentSnapshot())
            try data.write(to: fileURL, options: .atomic)
            if let saved = try? Self.decoder.decode(StoreFile.self, from: data) {
                apply(saved)
            }
            lastDiskMTime = diskMTime()
            lastSaveError = nil
        } catch {
            lastSaveError = "保存失败：\(error.localizedDescription)"
            NSLog("BarGoals: 保存失败：\(error)")
        }
    }

    private func pick<T: Equatable>(_ memory: T, _ disk: T, _ base: T) -> T {
        memory != base ? memory : disk
    }

    private func mergeByID<T: Identifiable & Equatable>(
        _ base: [T],
        _ disk: [T],
        _ memory: [T],
        combine: (T?, T, T) -> T
    ) -> [T] {
        let bMap = Dictionary(base.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let dMap = Dictionary(disk.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let mMap = Dictionary(memory.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var order = memory.map(\.id)
        for item in disk where mMap[item.id] == nil { order.append(item.id) }
        return order.compactMap { id -> T? in
            let b = bMap[id]
            let d = dMap[id]
            let m = mMap[id]
            if m == b { return d }
            if d == b { return m }
            if let m, let d { return combine(b, m, d) }
            return m ?? d
        }
    }

    private func mergeRoadmapItems(base: [RoadmapItem], disk: [RoadmapItem], memory: [RoadmapItem]) -> [RoadmapItem] {
        mergeByID(base, disk, memory) { b, m, d in
            let baseNote: String? = b?.note
            return RoadmapItem(
                id: m.id,
                title: pick(m.title, d.title, b?.title ?? m.title),
                isDone: pick(m.isDone, d.isDone, b?.isDone ?? m.isDone),
                note: pick(m.note as String?, d.note as String?, baseNote)
            )
        }
    }

    private func mergeRoadmap(base: Roadmap?, disk: Roadmap?, memory: Roadmap?) -> Roadmap? {
        if memory == base { return disk }
        if disk == base { return memory }
        guard let m = memory, let d = disk else { return memory ?? disk }
        let mergedStages = mergeByID(base?.stages ?? [], d.stages, m.stages) { b, ms, ds in
            RoadmapStage(
                id: ms.id,
                title: pick(ms.title, ds.title, b?.title ?? ms.title),
                items: mergeRoadmapItems(base: b?.items ?? [], disk: ds.items, memory: ms.items)
            )
        }
        return Roadmap(title: pick(m.title, d.title, base?.title ?? m.title), stages: mergedStages)
    }

    private func mergeStoreFiles(base: StoreFile, disk: StoreFile, memory: StoreFile) -> StoreFile {
        StoreFile(
            todos: mergeByID(base.todos, disk.todos, memory.todos) { b, m, d in
                Todo(
                    id: m.id,
                    title: pick(m.title, d.title, b?.title ?? m.title),
                    isDone: pick(m.isDone, d.isDone, b?.isDone ?? m.isDone),
                    createdAt: m.createdAt,
                    completedAt: pick(m.completedAt as Date?, d.completedAt as Date?, b?.completedAt as Date?)
                )
            },
            goals: mergeByID(base.goals, disk.goals, memory.goals) { b, m, d in
                Goal(
                    id: m.id,
                    title: pick(m.title, d.title, b?.title ?? m.title),
                    deadline: pick(m.deadline as Date?, d.deadline as Date?, b?.deadline as Date?),
                    progress: pick(m.progress, d.progress, b?.progress ?? m.progress),
                    createdAt: m.createdAt
                )
            },
            roadmap: mergeRoadmap(base: base.roadmap, disk: disk.roadmap, memory: memory.roadmap),
            focusSessions: mergeByID(base.focusSessions ?? [], disk.focusSessions ?? [], memory.focusSessions ?? []) { _, m, _ in m },
            focusStart: pick(memory.focusStart as Date?, disk.focusStart as Date?, base.focusStart as Date?),
            focusPausedElapsed: pick(
                memory.focusPausedElapsed as TimeInterval?,
                disk.focusPausedElapsed as TimeInterval?,
                base.focusPausedElapsed as TimeInterval?
            )
        )
    }
}
