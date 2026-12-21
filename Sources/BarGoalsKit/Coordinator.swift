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

    public func testGitHub(draft: AppConfig) async -> String {
        do {
            let token = draft.githubToken.trimmingCharacters(in: .whitespacesAndNewlines)
            let sha = try await GitHubClient().headSHA(
                repo: draft.repo.trimmingCharacters(in: .whitespacesAndNewlines),
                branch: draft.branch,
                token: token.isEmpty ? nil : token
            )
            return "✓ 连接成功：最新提交 \(sha.prefix(7))"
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

    // MARK: - Helpers

    private static func describe(_ error: Error) -> String {
        if let e = error as? LocalizedError, let desc = e.errorDescription {
            return desc
        }
        return error.localizedDescription
    }
}
