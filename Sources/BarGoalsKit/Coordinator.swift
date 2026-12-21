import Foundation
import Combine

@MainActor
public final class InspectionCoordinator: ObservableObject {
    public let store: Store
    public let reportStore: ReportStore

    @Published public var config: AppConfig
    public private(set) var state: RuntimeState
    @Published public private(set) var latestReport: InspectionReport?
    @Published public private(set) var isInspecting = false
    @Published public private(set) var lastError: String?

    @Published public private(set) var isImporting = false
    @Published public private(set) var importPlan: ImportPlan?
    @Published public private(set) var importMessage: String?
    @Published public private(set) var importError: String?

    @Published public private(set) var isPlanning = false
    @Published public private(set) var todoPlan: TodoPlan?
    @Published public private(set) var todoPlanSelection: Set<UUID> = []
    @Published public private(set) var planError: String?
    @Published public private(set) var planMessage: String?

    @Published public private(set) var isChatting = false
    @Published public private(set) var chatError: String?

    private var timer: Timer?

    public init(
        store: Store,
        reportStore: ReportStore = ReportStore(),
        config: AppConfig = ConfigStore.load(),
        state: RuntimeState = StateStore.load()
    ) {
        self.store = store
        self.reportStore = reportStore
        self.config = config
        self.state = state
        self.latestReport = reportStore.latest()
    }

    // MARK: - Scheduling

    public func start() {
        guard timer == nil else { return }
        Task { await checkSchedule() }
        let t = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.checkSchedule()
            }
        }
        timer = t
    }

    public func checkSchedule() async {
        guard !isInspecting else { return }
        reloadConfigFromDiskIfChanged()
        guard config.isInspectionConfigured else { return }
        if InspectionScheduler.isDue(
            now: Date(),
            lastInspectionAt: state.lastInspectionAt,
            hour: config.inspectHour,
            minute: config.inspectMinute
        ) {
            await runInspectionNow()
        }
    }

    /// 用户可能直接手改了 config.json，定时检查时同步一下。
    public func reloadConfigFromDiskIfChanged() {
        let disk = ConfigStore.load()
        if disk != config {
            config = disk
        }
    }

    // MARK: - Inspection

    public func runInspectionNow() async {
        guard !isInspecting else { return }
        reloadConfigFromDiskIfChanged()
        guard config.isInspectionConfigured else {
            lastError = "请先在设置里配置 GitHub 仓库与 DeepSeek API Key"
            return
        }
        isInspecting = true
        lastError = nil
        defer { isInspecting = false }
        do {
            let engine = InspectorEngine(config: config)
            let outcome = try await engine.inspect(
                goals: store.sortedGoals(),
                roadmap: store.roadmap,
                state: state,
                llm: nil
            )
            state = outcome.newState
            StateStore.save(state)
            if let report = outcome.report {
                try? reportStore.save(report)
                reportStore.prune()
                latestReport = report
            }
        } catch {
            lastError = Self.describe(error)
        }
    }

    // MARK: - Suggestions

    public func applyGoalSuggestion(_ suggestion: GoalSuggestion, in report: InspectionReport) {
        guard let goalID = suggestion.goalID else { return }
        store.setGoalProgress(id: goalID, progress: suggestion.suggestedProgress)
        updateReport(id: report.id) { $0.markApplied(suggestion.id) }
    }

    public func applyRoadmapSuggestion(_ suggestion: RoadmapSuggestion, in report: InspectionReport) {
        guard let itemID = suggestion.itemID else { return }
        store.setRoadmapItemDone(id: itemID, done: suggestion.suggestedDone)
        updateReport(id: report.id) { $0.markApplied(suggestion.id) }
    }

    public func ignoreSuggestion(_ suggestionID: UUID, reportID: UUID) {
        updateReport(id: reportID) { $0.markIgnored(suggestionID) }
    }

    private func updateReport(id: UUID, _ mutate: (inout InspectionReport) -> Void) {
        guard var report = latestReport, report.id == id else { return }
        mutate(&report)
        latestReport = report
        try? reportStore.save(report)
    }

    // MARK: - Report chat

    @discardableResult
    public func sendChatMessage(_ text: String) async -> Bool {
        guard !isChatting else { return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard let report = latestReport else {
            chatError = "还没有巡检报告，先巡检一次再对话"
            return false
        }
        reloadConfigFromDiskIfChanged()
        guard !config.llmAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            chatError = "请先在设置里填写 DeepSeek API Key"
            return false
        }
        isChatting = true
        chatError = nil
        defer { isChatting = false }

        var withUser = report
        withUser.chatHistory = (report.chatHistory ?? []) + [ChatMessage(role: "user", content: trimmed)]
        latestReport = withUser
        try? reportStore.save(withUser)
        do {
            let userPrompt = ChatPromptBuilder.user(
                report: withUser,
                goals: store.sortedGoals(),
                roadmap: store.roadmap,
                history: withUser.chatHistory ?? []
            )
            let reply = try await DeepSeekClient(config: config).complete(
                system: ChatPromptBuilder.system,
                user: userPrompt,
                jsonMode: false
            )
            var after = latestReport ?? withUser
            guard after.id == withUser.id else { return false }
            after.chatHistory = (after.chatHistory ?? []) + [
                ChatMessage(role: "assistant", content: reply.trimmingCharacters(in: .whitespacesAndNewlines)),
            ]
            latestReport = after
            try? reportStore.save(after)
            return true
        } catch {
            // 失败：撤回刚加入的 user 消息，方便修改后重发
            var reverted = latestReport ?? withUser
            if reverted.id == withUser.id {
                reverted.chatHistory = report.chatHistory
                latestReport = reverted
                try? reportStore.save(reverted)
            }
            chatError = Self.describe(error)
            return false
        }
    }

    public func clearChatHistory() {
        guard var report = latestReport else { return }
        guard report.chatHistory?.isEmpty == false else { return }
        report.chatHistory = nil
        latestReport = report
        try? reportStore.save(report)
        chatError = nil
    }

    // MARK: - Config

    public func saveConfig(_ new: AppConfig) {
        config = new
        do {
            try ConfigStore.save(new)
        } catch {
            lastError = "保存配置失败：\(error.localizedDescription)"
        }
    }

    public func testLLM(draft: AppConfig) async -> String {
        do {
            let client = DeepSeekClient(config: draft)
            let reply = try await client.complete(system: "", user: "请只回复 pong", jsonMode: false)
            return "✓ 连接成功：\(reply.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30))"
        } catch {
            return "✗ " + Self.describe(error)
        }
    }

    public func testSource(draft: AppConfig) async -> String {
        do {
            let source = try NotesSourceFactory.make(config: draft)
            let delta = try await source.delta(
                previous: nil,
                lookbackDays: max(1, draft.lookbackDays),
                now: Date()
            )
            var parts: [String] = []
            if !delta.commits.isEmpty {
                parts.append("\(delta.commits.count) 个提交")
            }
            parts.append("\(delta.files.count) 个变更文件")
            return "✓ 连接成功：回看期内 " + parts.joined(separator: "、")
        } catch {
            return "✗ " + Self.describe(error)
        }
    }

    // MARK: - Import

    public func runImport(text: String, draft: AppConfig) async {
        guard !isImporting else { return }
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else {
            importError = "请先粘贴要导入的文字"
            return
        }
        guard !draft.llmAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            importError = "请先填写 DeepSeek API Key"
            return
        }
        isImporting = true
        importError = nil
        importMessage = nil
        importPlan = nil
        defer { isImporting = false }
        do {
            let truncated = String(body.prefix(24000))
            let goals = store.sortedGoals()
            let prompt = ImportPromptBuilder.user(fileText: truncated, existingGoals: goals, roadmap: store.roadmap)
            let raw = try await DeepSeekClient(config: draft).complete(system: ImportPromptBuilder.system, user: prompt, jsonMode: true)
            let spec = try ImportParser.parse(raw)
            let plan = ImportMerger.makePlan(spec: spec, goals: goals, roadmap: store.roadmap)
            if plan.hasChanges {
                importPlan = plan
            } else {
                importMessage = "没有需要导入的变化"
            }
        } catch {
            importError = Self.describe(error)
        }
    }

    public func applyImport() {
        guard let plan = importPlan else { return }
        let lines = store.applyImportPlan(plan)
        importPlan = nil
        importMessage = "已导入：\n" + lines.joined(separator: "\n")
        state.lastImportAt = Date()
        StateStore.save(state)
    }

    public func cancelImport() {
        importPlan = nil
        importError = nil
    }

    // MARK: - Todo planning

    public func runTodoPlan(freeMinutes: Int, prompt: String) async {
        guard !isPlanning else { return }
        reloadConfigFromDiskIfChanged()
        guard !config.llmAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            planError = "请先在设置里填写 DeepSeek API Key"
            return
        }
        isPlanning = true
        planError = nil
        planMessage = nil
        todoPlan = nil
        todoPlanSelection = []
        defer { isPlanning = false }
        do {
            let userPrompt = TodoPlannerPromptBuilder.user(
                now: Date(),
                goals: store.sortedGoals(),
                roadmap: store.roadmap,
                activeTodos: store.todoGroups().active,
                freeMinutes: freeMinutes,
                userPrompt: prompt
            )
            let raw = try await DeepSeekClient(config: config).complete(
                system: TodoPlannerPromptBuilder.system,
                user: userPrompt,
                jsonMode: true
            )
            let parsed = try TodoPlanParser.parse(raw)
            let plan = TodoPlan(createdAt: Date(), summary: parsed.summary, items: parsed.items)
            todoPlan = plan
            todoPlanSelection = Set(plan.items.map(\.id))
        } catch {
            planError = Self.describe(error)
        }
    }

    public func toggleTodoPlanSelection(id: UUID) {
        guard todoPlan != nil else { return }
        if todoPlanSelection.contains(id) {
            todoPlanSelection.remove(id)
        } else {
            todoPlanSelection.insert(id)
        }
    }

    public func applyTodoPlan() {
        guard let plan = todoPlan else { return }
        let titles = plan.items.filter { todoPlanSelection.contains($0.id) }.map(\.title)
        for title in titles {
            store.addTodo(title: title)
        }
        todoPlan = nil
        todoPlanSelection = []
        planError = nil
        planMessage = titles.isEmpty ? "没有选择要导入的待办" : "已导入 \(titles.count) 项待办"
    }

    public func cancelTodoPlan() {
        todoPlan = nil
        todoPlanSelection = []
        planError = nil
    }

    // MARK: - Helpers

    private static func describe(_ error: Error) -> String {
        if let e = error as? LocalizedError, let desc = e.errorDescription {
            return desc
        }
        return error.localizedDescription
    }
}
