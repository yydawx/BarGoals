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

    @Published public private(set) var assistantMessages: [AssistantMessage] = []
    @Published public private(set) var isAssistantResponding = false
    @Published public private(set) var assistantError: String?
    @Published public private(set) var userProfile: String = ""

    private var timer: Timer?
    private let chatFileURL: URL
    let configFileURL: URL
    let stateFileURL: URL
    let profileFileURL: URL
    let imagesDirURL: URL
    let promptOverrideURL: URL
    let llmFactory: (AppConfig) -> any LLMCompleting

    public init(
        store: Store,
        reportStore: ReportStore = ReportStore(),
        config: AppConfig = ConfigStore.load(),
        state: RuntimeState = StateStore.load(),
        chatFileURL: URL = AppPaths.assistantChatFile,
        configFileURL: URL = AppPaths.configFile,
        stateFileURL: URL = AppPaths.stateFile,
        profileFileURL: URL = AppPaths.profileFile,
        imagesDirURL: URL = AppPaths.imagesDir,
        promptOverrideURL: URL = AppPaths.promptFile,
        llmFactory: @escaping (AppConfig) -> any LLMCompleting = { DeepSeekClient(config: $0) }
    ) {
        self.store = store
        self.reportStore = reportStore
        self.config = config
        self.state = state
        self.chatFileURL = chatFileURL
        self.configFileURL = configFileURL
        self.stateFileURL = stateFileURL
        self.profileFileURL = profileFileURL
        self.imagesDirURL = imagesDirURL
        self.promptOverrideURL = promptOverrideURL
        self.llmFactory = llmFactory
        self.latestReport = reportStore.latest()
        self.assistantMessages = Self.loadAssistantMessages(from: chatFileURL)
        self.userProfile = (try? String(contentsOf: profileFileURL, encoding: .utf8)) ?? ""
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

    deinit {
        timer?.invalidate()
    }

    public func checkSchedule() async {
        guard !isInspecting else { return }
        syncExternalChanges()
        reloadConfigFromDiskIfChanged()
        guard config.isInspectionConfigured else { return }
        if InspectionScheduler.isAutoDue(
            now: Date(),
            lastInspectionAt: state.lastInspectionAt,
            lastInspectionAttemptAt: state.lastInspectionAttemptAt,
            inspectionFailureCount: state.inspectionFailureCount,
            hour: config.inspectHour,
            minute: config.inspectMinute
        ) {
            await runInspectionNow()
        }
    }

    /// 同步外部进程（如 CLI）对 data.json / state.json / 报告目录的写入。
    public func syncExternalChanges() {
        store.reloadFromDiskIfChanged()
        let diskState = StateStore.load(from: stateFileURL)
        if diskState != state {
            state = diskState
        }
        if !isChatting, let diskLatest = reportStore.latest(), diskLatest != latestReport {
            latestReport = diskLatest
        }
    }

    /// 用户可能直接手改了 config.json，定时检查时同步一下；文件被删或解析失败都保留当前有效配置。
    public func reloadConfigFromDiskIfChanged() {
        guard FileManager.default.fileExists(atPath: configFileURL.path) else { return }
        do {
            let disk = try ConfigStore.loadChecked(from: configFileURL)
            if disk != config {
                config = disk
            }
        } catch {
            let message = "config.json 解析失败，已保留当前配置（请检查 JSON 格式）"
            if lastError != message { lastError = message }
        }
    }

    public func loadConfigDraft() -> AppConfig {
        (try? ConfigStore.loadChecked(from: configFileURL)) ?? config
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
            let engine = InspectorEngine(config: config, promptOverrideURL: promptOverrideURL)
            let profile = (try? String(contentsOf: profileFileURL, encoding: .utf8)) ?? userProfile
            let outcome = try await engine.inspect(
                goals: store.sortedGoals(),
                roadmap: store.roadmap,
                todos: store.todos,
                profile: profile,
                state: state,
                llm: llmFactory(config)
            )
            if outcome.skippedNoChanges {
                // 无变更：只推进检查时间并清零失败退避，不生成空报告、不覆盖 latestReport、不触发 prune
                state = try StateStore.update(to: stateFileURL) { s in
                    s.lastInspectionAt = outcome.newState.lastInspectionAt
                    s.lastInspectionAttemptAt = nil
                    s.inspectionFailureCount = nil
                }
                return
            }
            if let report = outcome.report {
                // 先成功落盘报告，再推进检查点；任一步失败都保留旧水位便于下次重试
                try reportStore.save(report)
                let merged = try StateStore.update(to: stateFileURL) { s in
                    s.lastCheckedSHA = outcome.newState.lastCheckedSHA
                    s.lastInspectionAt = outcome.newState.lastInspectionAt
                    s.lastInspectionAttemptAt = nil
                    s.inspectionFailureCount = nil
                }
                reportStore.prune()
                cleanupOrphanImages()
                state = merged
                latestReport = report
            }
        } catch {
            let attemptAt = Date()
            if let merged = try? StateStore.update(to: stateFileURL, { s in
                s.lastInspectionAttemptAt = attemptAt
                let prev = s.inspectionFailureCount ?? 0
                if case LLMError.http(let code, _) = error, [400, 401, 402].contains(code) {
                    s.inspectionFailureCount = max(prev, 4)
                } else {
                    s.inspectionFailureCount = prev + 1
                }
            }) {
                state = merged
            }
            lastError = Self.describe(error)
        }
    }

    // MARK: - Suggestions

    public func applyGoalSuggestion(_ suggestion: GoalSuggestion, in report: InspectionReport) {
        guard let goalID = suggestion.goalID else { return }
        guard store.setGoalProgress(id: goalID, progress: suggestion.suggestedProgress) else {
            chatError = "无法应用：对应目标已不存在"
            return
        }
        updateReport(id: report.id) { $0.markApplied(suggestion.id) }
    }

    public func applyRoadmapSuggestion(_ suggestion: RoadmapSuggestion, in report: InspectionReport) {
        guard let itemID = suggestion.itemID else { return }
        guard store.setRoadmapItemDone(id: itemID, done: suggestion.suggestedDone) else {
            chatError = "无法应用：对应路线图条目已不存在"
            return
        }
        updateReport(id: report.id) { $0.markApplied(suggestion.id) }
    }

    public func ignoreSuggestion(_ suggestionID: UUID, reportID: UUID) {
        updateReport(id: reportID) { $0.markIgnored(suggestionID) }
    }

    public func applyChatAction(messageID: UUID, actionID: UUID) {
        guard var report = latestReport,
              let mi = report.chatHistory?.firstIndex(where: { $0.id == messageID }),
              let ai = report.chatHistory?[mi].actions?.firstIndex(where: { $0.id == actionID }) else { return }
        let action = report.chatHistory![mi].actions![ai]
        guard action.applied != true, action.ignored != true else { return }
        if applyToStore(action) {
            report.chatHistory?[mi].actions?[ai].applied = true
            chatError = nil
            latestReport = report
            try? reportStore.save(report)
        } else {
            chatError = "无法应用：条目不存在、同名有歧义，或日期/参数格式不正确"
        }
    }

    public func ignoreChatAction(messageID: UUID, actionID: UUID) {
        guard var report = latestReport,
              let mi = report.chatHistory?.firstIndex(where: { $0.id == messageID }),
              let ai = report.chatHistory?[mi].actions?.firstIndex(where: { $0.id == actionID }) else { return }
        guard report.chatHistory![mi].actions![ai].applied != true else { return }
        report.chatHistory?[mi].actions?[ai].ignored = true
        latestReport = report
        try? reportStore.save(report)
    }

    /// 一键应用某一聊轮消息里的全部待处理建议，不影响其它轮次。
    public func applyAllChatActions(messageID: UUID) {
        guard var report = latestReport,
              let mi = report.chatHistory?.firstIndex(where: { $0.id == messageID }) else { return }
        let pending = report.chatHistory![mi].pendingActions
        guard !pending.isEmpty else { return }
        let result = applyPendingInBatch(pending)
        if var actions = report.chatHistory?[mi].actions {
            for i in actions.indices where result.applied.contains(actions[i].id) {
                actions[i].applied = true
            }
            report.chatHistory?[mi].actions = actions
        }
        chatError = result.failedCount > 0 ? "\(result.failedCount) 项建议未应用（条目不存在/有歧义或参数格式不正确）" : nil
        latestReport = report
        try? reportStore.save(report)
    }

    private func updateReport(id: UUID, _ mutate: (inout InspectionReport) -> Void) {
        guard var report = latestReport, report.id == id else { return }
        mutate(&report)
        latestReport = report
        try? reportStore.save(report)
    }

    // MARK: - Report chat

    private func saveImageFile(_ data: Data, mime: String) -> String? {
        let ext: String
        switch mime.lowercased() {
        case "image/jpeg", "image/jpg": ext = "jpg"
        case "image/gif": ext = "gif"
        case "image/webp": ext = "webp"
        default: ext = "png"
        }
        let name = "\(UUID().uuidString).\(ext)"
        do {
            try FileManager.default.createDirectory(at: imagesDirURL, withIntermediateDirectories: true)
            try data.write(to: imagesDirURL.appendingPathComponent(name), options: .atomic)
            return name
        } catch {
            return nil
        }
    }

    @discardableResult
    public func sendChatMessage(_ text: String, imageData: Data? = nil, imageMime: String = "image/png") async -> Bool {
        guard !isChatting else { return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || imageData != nil else { return false }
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

        let normalizedPNG = imageData.flatMap { ClipboardImage.normalizedPNG(from: $0) }
        let sendImageData = normalizedPNG ?? imageData
        let sendImageMime = normalizedPNG != nil ? "image/png" : imageMime

        let userMessage = ChatMessage(
            role: "user",
            content: trimmed,
            imageFile: sendImageData.flatMap { saveImageFile($0, mime: sendImageMime) }
        )
        var withUser = report
        withUser.chatHistory = (report.chatHistory ?? []) + [userMessage]
        do {
            try reportStore.save(withUser)
        } catch {
            chatError = "对话保存失败：\(error.localizedDescription)"
            return false
        }
        latestReport = withUser
        do {
            let goals = store.sortedGoals()
            let userPrompt = ChatPromptBuilder.user(
                report: withUser,
                goals: goals,
                roadmap: store.roadmap,
                history: withUser.chatHistory ?? [],
                recentReports: reportStore.recent(limit: 10)
            )
            let raw = try await llmFactory(config).complete(
                system: ChatPromptBuilder.system,
                user: userPrompt,
                imageData: sendImageData,
                imageMime: sendImageMime,
                jsonMode: true
            )
            let parsed = try AssistantParser.parse(raw, goals: goals, roadmap: store.roadmap)
            let replyText = parsed.droppedCount > 0
                ? parsed.reply + "\n\n（有 \(parsed.droppedCount) 条建议格式不完整，未生成卡片）"
                : parsed.reply
            let replyMessage = ChatMessage(
                role: "assistant",
                content: replyText,
                actions: parsed.actions.isEmpty ? nil : parsed.actions
            )
            if var after = latestReport, after.id == withUser.id {
                after.chatHistory = (after.chatHistory ?? []) + [replyMessage]
                do {
                    try reportStore.save(after)
                    latestReport = after
                } catch {
                    lastError = "对话保存失败：\(error.localizedDescription)"
                }
                return true
            } else {
                // 在途期间新巡检替换了 latestReport：把回复写回它原本所属的报告，绝不静默丢弃
                _ = try? reportStore.update(id: withUser.id) { r in
                    r.chatHistory = (r.chatHistory ?? []) + [replyMessage]
                }
                chatError = "回复已保存到上一份报告（当前窗口显示的是新巡检报告）"
                return true
            }
        } catch {
            // 定点回滚：只移除本次发送的 user 消息，保留在途期间用户做过的应用/忽略等修改
            if var current = latestReport, current.id == withUser.id {
                current.chatHistory = current.chatHistory?.filter { $0.id != userMessage.id }
                latestReport = current
                try? reportStore.save(current)
            } else {
                _ = try? reportStore.update(id: withUser.id) { r in
                    r.chatHistory = r.chatHistory?.filter { $0.id != userMessage.id }
                }
            }
            if let file = userMessage.imageFile {
                try? FileManager.default.removeItem(at: imagesDirURL.appendingPathComponent(file))
            }
            chatError = Self.describe(error)
            return false
        }
    }

    public func clearChatHistory() {
        guard !isChatting else { return }
        guard var report = latestReport else { return }
        guard report.chatHistory?.isEmpty == false else { return }
        report.chatHistory = nil
        latestReport = report
        try? reportStore.save(report)
        chatError = nil
        cleanupOrphanImages()
    }

    /// 清理不再被任何现存报告或助手对话引用的图片文件。
    private func cleanupOrphanImages() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: imagesDirURL.path) else { return }
        var referenced = Set(assistantMessages.compactMap(\.imageFile))
        for report in reportStore.all() {
            referenced.formUnion((report.chatHistory ?? []).compactMap(\.imageFile))
        }
        for file in files where !referenced.contains(file) {
            try? fm.removeItem(at: imagesDirURL.appendingPathComponent(file))
        }
    }

    // MARK: - Config

    public func saveConfig(_ new: AppConfig) throws {
        try ConfigStore.save(new, to: configFileURL)
        config = new
        lastError = nil
        if let updated = try? StateStore.update(to: stateFileURL, { s in
            s.inspectionFailureCount = nil
            s.lastInspectionAttemptAt = nil
        }) {
            state = updated
        }
    }

    public func testLLM(draft: AppConfig) async -> String {
        do {
            let client = llmFactory(draft)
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
                since: nil,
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
            let raw = try await llmFactory(draft).complete(system: ImportPromptBuilder.system, user: prompt, jsonMode: true)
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
        importMessage = lines.count == 1 && lines[0] == "没有需要导入的变化"
            ? lines[0]
            : "已导入：\n" + lines.joined(separator: "\n")
        do {
            state = try StateStore.update(to: stateFileURL) { $0.lastImportAt = Date() }
        } catch {
            lastError = "导入状态保存失败：\(error.localizedDescription)"
        }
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
            let raw = try await llmFactory(config).complete(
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
        var existingActive = Set(store.todos.filter { !$0.isDone }.map { TitleMatch.normalize($0.title) })
        var titles: [String] = []
        for item in plan.items where todoPlanSelection.contains(item.id) {
            let key = TitleMatch.normalize(item.title)
            guard !existingActive.contains(key) else { continue }
            existingActive.insert(key)
            titles.append(item.title)
        }
        store.performBatch {
            for title in titles {
                store.addTodo(title: title)
            }
        }
        todoPlan = nil
        todoPlanSelection = []
        planError = nil
        planMessage = titles.isEmpty ? "没有需要导入的新待办（为空或已存在同名待办）" : "已导入 \(titles.count) 项待办"
    }

    public func cancelTodoPlan() {
        todoPlan = nil
        todoPlanSelection = []
        planError = nil
    }

    // MARK: - AI assistant

    private static let assistantEncoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private static let assistantDecoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private static func loadAssistantMessages(from url: URL) -> [AssistantMessage] {
        guard let data = try? Data(contentsOf: url),
              let messages = try? assistantDecoder.decode([AssistantMessage].self, from: data) else {
            return []
        }
        return messages
    }

    private func saveAssistantMessages() {
        do {
            try FileManager.default.createDirectory(
                at: chatFileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try Self.assistantEncoder.encode(assistantMessages)
            try data.write(to: chatFileURL, options: .atomic)
        } catch {
            NSLog("BarGoals: 保存助手对话失败：\(error)")
        }
    }

    @discardableResult
    public func sendAssistantMessage(_ text: String, imageData: Data? = nil, imageMime: String = "image/png") async -> Bool {
        guard !isAssistantResponding else { return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || imageData != nil else { return false }
        reloadConfigFromDiskIfChanged()
        guard !config.llmAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            assistantError = "请先在设置里填写 DeepSeek API Key"
            return false
        }
        isAssistantResponding = true
        assistantError = nil
        defer { isAssistantResponding = false }

        let normalizedPNG = imageData.flatMap { ClipboardImage.normalizedPNG(from: $0) }
        let sendImageData = normalizedPNG ?? imageData
        let sendImageMime = normalizedPNG != nil ? "image/png" : imageMime

        let userMessage = AssistantMessage(
            role: "user",
            content: trimmed,
            imageFile: sendImageData.flatMap { saveImageFile($0, mime: sendImageMime) }
        )
        assistantMessages.append(userMessage)
        saveAssistantMessages()
        do {
            let goals = store.sortedGoals()
            let prompt = AssistantPromptBuilder.user(
                goals: goals,
                roadmap: store.roadmap,
                todos: store.todoGroups().active,
                profile: userProfile,
                reports: reportStore.recent(limit: 10),
                history: assistantMessages
            )
            let raw = try await llmFactory(config).complete(
                system: AssistantPromptBuilder.system,
                user: prompt,
                imageData: sendImageData,
                imageMime: sendImageMime,
                jsonMode: true
            )
            let parsed = try AssistantParser.parse(raw, goals: goals, roadmap: store.roadmap)
            var profileUpdated = false
            if let rawProfile = parsed.profile?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawProfile.isEmpty {
                let newProfile = String(rawProfile.prefix(3000))
                if newProfile != userProfile.trimmingCharacters(in: .whitespacesAndNewlines) {
                    userProfile = newProfile
                    saveUserProfileFile(newProfile)
                    profileUpdated = true
                }
            }
            let replyText = parsed.droppedCount > 0
                ? parsed.reply + "\n\n（有 \(parsed.droppedCount) 条建议格式不完整，未生成卡片）"
                : parsed.reply
            assistantMessages.append(AssistantMessage(
                role: "assistant",
                content: replyText,
                actions: parsed.actions.isEmpty ? nil : parsed.actions,
                profileUpdated: profileUpdated ? true : nil
            ))
            saveAssistantMessages()
            return true
        } catch {
            // 定点回滚：只移除本次发送的 user 消息，保留请求在途期间已应用的建议状态
            assistantMessages.removeAll { $0.id == userMessage.id }
            saveAssistantMessages()
            if let file = userMessage.imageFile {
                try? FileManager.default.removeItem(at: imagesDirURL.appendingPathComponent(file))
            }
            assistantError = Self.describe(error)
            return false
        }
    }

    public func applyAssistantAction(messageID: UUID, actionID: UUID) {
        guard let mi = assistantMessages.firstIndex(where: { $0.id == messageID }),
              let ai = assistantMessages[mi].actions?.firstIndex(where: { $0.id == actionID }) else { return }
        let action = assistantMessages[mi].actions![ai]
        guard action.applied != true, action.ignored != true else { return }
        if applyToStore(action) {
            assistantMessages[mi].actions?[ai].applied = true
            assistantError = nil
            saveAssistantMessages()
        } else {
            assistantError = "无法应用：条目不存在、同名有歧义，或日期/参数格式不正确"
        }
    }

    /// 一键应用某一条助手消息里的全部待处理建议（已单独忽略/已应用的跳过）。
    public func applyAllAssistantActions(messageID: UUID) {
        guard let index = assistantMessages.firstIndex(where: { $0.id == messageID }) else { return }
        let pending = assistantMessages[index].pendingActions
        guard !pending.isEmpty else { return }
        let result = applyPendingInBatch(pending)
        if var actions = assistantMessages[index].actions {
            for i in actions.indices where result.applied.contains(actions[i].id) {
                actions[i].applied = true
            }
            assistantMessages[index].actions = actions
        }
        assistantError = result.failedCount > 0 ? "\(result.failedCount) 项建议未应用（条目不存在/有歧义或参数格式不正确）" : nil
        saveAssistantMessages()
    }

    public func ignoreAssistantAction(messageID: UUID, actionID: UUID) {
        guard let mi = assistantMessages.firstIndex(where: { $0.id == messageID }),
              let ai = assistantMessages[mi].actions?.firstIndex(where: { $0.id == actionID }) else { return }
        guard assistantMessages[mi].actions![ai].applied != true else { return }
        assistantMessages[mi].actions?[ai].ignored = true
        saveAssistantMessages()
    }

    public func clearAssistantChat() {
        guard !isAssistantResponding else { return }
        assistantMessages = []
        assistantError = nil
        saveAssistantMessages()
        cleanupOrphanImages()
    }

    private func saveUserProfileFile(_ text: String) {
        do {
            try FileManager.default.createDirectory(
                at: profileFileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try text.write(to: profileFileURL, atomically: true, encoding: .utf8)
        } catch {
            lastError = "用户档案保存失败：\(error.localizedDescription)"
            NSLog("BarGoals: 保存用户档案失败：\(error)")
        }
    }

    public func saveUserProfile(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        userProfile = trimmed
        saveUserProfileFile(trimmed)
    }

    private func findGoalID(preferredID: UUID? = nil, title: String?, exactOnly: Bool = false) -> UUID? {
        if let preferredID, store.goals.contains(where: { $0.id == preferredID }) {
            return preferredID
        }
        guard let title else { return nil }
        let titles = store.goals.map(\.title)
        let idx = exactOnly ? TitleMatch.exactIndex(of: title, in: titles) : TitleMatch.index(of: title, in: titles)
        return idx.map { store.goals[$0].id }
    }

    private func findRoadmapItem(
        preferredItemID: UUID? = nil,
        stage: String?,
        item: String?,
        exactOnly: Bool = false
    ) -> (stageID: UUID, itemID: UUID)? {
        guard let roadmap = store.roadmap else { return nil }
        if let preferredItemID {
            for st in roadmap.stages {
                if st.items.contains(where: { $0.id == preferredItemID }) {
                    return (st.id, preferredItemID)
                }
            }
        }
        guard let stage, let item else { return nil }
        let stageTitles = roadmap.stages.map(\.title)
        guard let si = exactOnly
            ? TitleMatch.exactIndex(of: stage, in: stageTitles)
            : TitleMatch.index(of: stage, in: stageTitles) else { return nil }
        let target = roadmap.stages[si]
        let itemTitles = target.items.map(\.title)
        guard let ii = exactOnly
            ? TitleMatch.exactIndex(of: item, in: itemTitles)
            : TitleMatch.index(of: item, in: itemTitles) else { return nil }
        return (target.id, target.items[ii].id)
    }

    private func applyPendingInBatch(_ actions: [AssistantAction]) -> (applied: Set<UUID>, failedCount: Int) {
        var applied: Set<UUID> = []
        store.performBatch {
            for action in actions where applyToStore(action) {
                applied.insert(action.id)
            }
        }
        return (applied, actions.count - applied.count)
    }

    private func applyToStore(_ action: AssistantAction) -> Bool {
        switch action.kind {
        case "set_goal_progress":
            guard let id = findGoalID(preferredID: action.goalID, title: action.goal),
                  let progress = action.progress, progress.isFinite else { return false }
            return store.setGoalProgress(id: id, progress: progress)
        case "set_goal_deadline":
            guard let id = findGoalID(preferredID: action.goalID, title: action.goal) else { return false }
            if let rawDeadline = action.deadline {
                // 非空字符串解析失败绝不当作“清空截止日期”
                guard let date = ImportMerger.parseDeadline(rawDeadline) else { return false }
                store.setGoalDeadline(id: id, deadline: date)
            } else {
                store.setGoalDeadline(id: id, deadline: nil)
            }
            return true
        case "add_goal":
            guard let title = action.title ?? action.goal, !title.isEmpty else { return false }
            if store.goals.contains(where: { TitleMatch.normalize($0.title) == TitleMatch.normalize(title) }) {
                return true
            }
            store.addGoal(title: title, deadline: ImportMerger.parseDeadline(action.deadline))
            return true
        case "delete_goal":
            guard let id = findGoalID(preferredID: action.goalID, title: action.goal, exactOnly: true) else { return false }
            store.deleteGoal(id: id)
            return true
        case "set_item_done":
            guard let ids = findRoadmapItem(
                preferredItemID: action.itemID,
                stage: action.stage,
                item: action.item
            ), let done = action.done else { return false }
            return store.setRoadmapItemDone(id: ids.itemID, done: done)
        case "set_item_note":
            guard let ids = findRoadmapItem(
                preferredItemID: action.itemID,
                stage: action.stage,
                item: action.item
            ), let note = action.note else { return false }
            store.setRoadmapItemNote(id: ids.itemID, note: note)
            return true
        case "add_item":
            guard let stage = action.stage, let item = action.item, !item.isEmpty,
                  let roadmap = store.roadmap else { return false }
            // 只放进已存在的阶段（规范化精确匹配），绝不因简称没匹配上而凭空新建顶层阶段
            guard let si = TitleMatch.exactIndex(of: stage, in: roadmap.stages.map(\.title)) else { return false }
            let targetStage = roadmap.stages[si]
            if targetStage.items.contains(where: { TitleMatch.normalize($0.title) == TitleMatch.normalize(item) }) {
                return true
            }
            store.addRoadmapItem(stageTitle: targetStage.title, title: item, note: action.note)
            return true
        case "delete_item":
            guard let ids = findRoadmapItem(
                preferredItemID: action.itemID,
                stage: action.stage,
                item: action.item,
                exactOnly: true
            ) else { return false }
            store.deleteRoadmapItem(id: ids.itemID)
            return true
        default:
            return false
        }
    }

    // MARK: - Helpers

    private static func describe(_ error: Error) -> String {
        if let e = error as? LocalizedError, let desc = e.errorDescription {
            return desc
        }
        return error.localizedDescription
    }
}
