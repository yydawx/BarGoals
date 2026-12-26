import Foundation
import Testing
@testable import BarGoalsKit

private final class URLProtocolStub: URLProtocol, @unchecked Sendable {
    struct Entry {
        let status: Int
        let headers: [String: String]
        let body: Data

        static func json(_ status: Int, _ json: String, headers: [String: String] = [:]) -> Entry {
            Entry(status: status, headers: headers, body: Data(json.utf8))
        }
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var handlers: [String: [Entry]] = [:]

    static func register(path: String, entries: [Entry]) {
        lock.lock()
        defer { lock.unlock() }
        handlers[path] = entries
    }

    static func pop(path: String) -> Entry? {
        lock.lock()
        defer { lock.unlock() }
        guard var list = handlers[path], !list.isEmpty else { return nil }
        let first = list.removeFirst()
        handlers[path] = list
        return first
    }

    static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [URLProtocolStub.self]
        return URLSession(configuration: config)
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let path = request.url?.path ?? ""
        guard let entry = Self.pop(path: path) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "https://stub.local")!,
            statusCode: entry.status,
            httpVersion: "HTTP/1.1",
            headerFields: entry.headers
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: entry.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

}

private extension URLProtocolStub {
}

@MainActor
struct AIEngineRegressionTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bg-ai-reg-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - C1 NaN/Inf safety

    @Test func nanAndInfNeverReachModelsOrCrashFormatting() throws {
        let parsed = try AssistantParser.parse("""
        {"reply":"看看","actions":[
          {"type":"set_goal_progress","goal":"G","progress":"nan"},
          {"type":"set_goal_progress","goal":"G","progress":"inf"},
          {"type":"set_goal_progress","goal":"G","progress":"1e999"}
        ]}
        """)
        #expect(parsed.actions.isEmpty)
        #expect(parsed.reply == "看看")

        let reportParsed = try ReportParser.parse("""
        {"summary":"s","learning_volume":{"grade":"A","comment":"c"},"goal_updates":[{"goal":"G","suggested_progress":"nan"}]}
        """, goals: [Goal(title: "G")], roadmap: nil)
        #expect(reportParsed.goalSuggestions.isEmpty)

        let manual = AssistantAction(kind: "set_goal_progress", goal: "G", progress: .nan)
        #expect(manual.summaryText.contains("?"))

        #expect(TodoPlanParser.freeMinutes(from: "inf") == 120)
        #expect(TodoPlanParser.freeMinutes(from: "nan") == 120)
        #expect(TodoPlanParser.freeMinutes(from: "1e300") == 720)
        #expect(TodoPlanParser.freeMinutes(from: "-5") == 10)
        #expect(TodoPlanParser.freeMinutes(from: "2.5") == 150)
    }

    // MARK: - M9 JSON cleaning & parsing

    @Test func stripFencesKeepsJSONWithMultipleInnerCodeBlocks() throws {
        let json = """
        {
          "reply": "示例一：\\n```bash\\necho {a}\\n```\\n示例二：\\n```swift\\nlet x = [1: 2]\\n```\\n结束",
          "actions": [
            {"type": "set_item_note", "stage": "基础", "item": "环境", "note": "```python\\nprint({})\\n```"}
          ]
        }
        """
        let parsed = try AssistantParser.parse(json)
        #expect(parsed.reply.contains("```bash"))
        #expect(parsed.reply.contains("echo {a}"))
        #expect(parsed.reply.contains("let x = [1: 2]"))
        #expect(parsed.actions.count == 1)
        #expect(parsed.actions[0].note?.contains("```python") == true)
    }

    @Test func importAndTodoPlanTolerateTypeDrift() throws {
        let spec = try ImportParser.parse("""
        {"goals":[{"title":"目标A","deadline":"2027/05/01"}],
         "roadmap":{"stages":[
           {"title":"基础","items":[
             {"title":"条目1","done":"true","note":["子要点1","子要点2"]},
             {"done":false,"note":"缺少标题的坏条目应被跳过"}
           ]}
         ]}}
        """)
        #expect(spec.goals?.count == 1)
        #expect(ImportMerger.parseDeadline(spec.goals?.first?.deadline) != nil)
        let item = try #require(spec.roadmap?.stages?.first?.items?.first)
        #expect(item.done == true)
        #expect(item.note == "子要点1\n子要点2")
        #expect(spec.roadmap?.stages?.first?.items?.count == 1)

        var todosJSON = "{\"summary\":\"计划\",\"todos\":[{\"title\":\"重复\",\"minutes\":\"45分钟\"}"
        for i in 0..<9 {
            todosJSON += ",{\"title\":\"任务\(i)\",\"minutes\":30}"
        }
        todosJSON += "]}"
        let plan = try TodoPlanParser.parse(todosJSON)
        #expect(plan.items.count == 8)
        #expect(plan.items[0].minutes == 45)
    }

    // MARK: - M7 Suggestion application safety

    private final class QueueLLM: LLMCompleting, @unchecked Sendable {
        var replies: [String]
        init(_ replies: [String]) { self.replies = replies }
        func complete(system: String, user: String, jsonMode: Bool) async throws -> String {
            replies.isEmpty ? "{\"reply\":\"ok\",\"actions\":[]}" : replies.removeFirst()
        }
    }

    @Test func suggestionApplicationDoesNotDeleteOrClearWrongData() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = Store(fileURL: dir.appendingPathComponent("data.json"))
        let due = Date(timeIntervalSince1970: 1_800_000_000)
        store.addGoal(title: "完成 K230 板卡 PR", deadline: due)
        store.addRoadmapItem(stageTitle: "第一阶段：基础", title: "环境搭建", note: "原始备注")

        let actionPayloads: [(String, Bool)] = [
            // 1. 模糊子串绝不用于删除：只剩「完成 K230 板卡 PR」时，delete "K230" 不得误删
            ("{\"type\":\"delete_goal\",\"goal\":\"K230\"}", false),
            // 2. 非法日期字符串不得清空已有截止日期
            ("{\"type\":\"set_goal_deadline\",\"goal\":\"完成 K230 板卡 PR\",\"deadline\":\"下周五\"}", false),
            // 3. set_item_done 缺 done 不默认勾选
            ("{\"type\":\"set_item_done\",\"stage\":\"第一阶段：基础\",\"item\":\"环境搭建\"}", false),
            // 4. note 空字符串清空备注
            ("{\"type\":\"set_item_note\",\"stage\":\"第一阶段：基础\",\"item\":\"环境搭建\",\"note\":\"\"}", true),
            // 5. 可唯一匹配的简称预绑定为真实阶段名展示在卡片上，绝不新建阶段；完全不存在的阶段则拒绝
            ("{\"type\":\"add_item\",\"stage\":\"第一阶段\",\"item\":\"简称条目\"}", true),
            ("{\"type\":\"add_item\",\"stage\":\"完全不存在的阶段XYZ\",\"item\":\"幽灵条目\"}", false),
            ("{\"type\":\"add_item\",\"stage\":\"第一阶段：基础\",\"item\":\"新条目\"}", true),
            ("{\"type\":\"add_item\",\"stage\":\"第一阶段：基础\",\"item\":\"新条目\"}", true),
            // 6. 显式 null 清空截止日期
            ("{\"type\":\"set_goal_deadline\",\"goal\":\"完成 K230 板卡 PR\",\"deadline\":null}", true),
        ]
        let replies = actionPayloads.map { "{\"reply\":\"好\",\"actions\":[\($0.0)]}" }
        var cfg = AppConfig()
        cfg.llmAPIKey = "sk-test"
        let llm = QueueLLM(replies)
        let liveCoord = InspectionCoordinator(
            store: store,
            reportStore: ReportStore(dir: dir.appendingPathComponent("reports")),
            config: cfg,
            state: RuntimeState(),
            chatFileURL: dir.appendingPathComponent("assistant.json"),
            configFileURL: dir.appendingPathComponent("config.json"),
            stateFileURL: dir.appendingPathComponent("state.json"),
            profileFileURL: dir.appendingPathComponent("profile.md"),
            imagesDirURL: dir.appendingPathComponent("images"),
            promptOverrideURL: dir.appendingPathComponent("prompt.md"),
            llmFactory: { _ in llm }
        )

        for (index, expected) in actionPayloads.map(\.1).enumerated() {
            let okSend = await liveCoord.sendAssistantMessage("执行第\(index)条建议")
            #expect(okSend)
            guard let msg = liveCoord.assistantMessages.last else {
                Issue.record("Expected assistant message for case \(index)")
                continue
            }
            if let action = msg.actions?.first {
                liveCoord.applyAssistantAction(messageID: msg.id, actionID: action.id)
            }
            let applied = liveCoord.assistantMessages.last?.actions?.first?.applied == true
            #expect(applied == expected, "case \(index) expected applied=\(expected), got \(applied)")
        }

        #expect(store.goals.count == 1, "模糊 delete 不应删掉目标")
        #expect(store.goals[0].deadline == nil, "最后显式 null 应清空截止日期")
        #expect(store.roadmap?.stages.count == 1, "简称不应凭空新建阶段")
        #expect(store.roadmap?.stages[0].items[0].isDone == false, "缺 done 不应默认勾选")
        #expect(store.roadmap?.stages[0].items[0].note == nil, "空 note 应清空备注")
        #expect(store.roadmap?.stages[0].items.filter { $0.title == "新条目" }.count == 1, "重复 add_item 不应重复新增")
        #expect(store.roadmap?.stages[0].items.contains { $0.title == "简称条目" } == true)
        #expect(store.roadmap?.stages[0].items.contains { $0.title == "幽灵条目" } != true)

        // 解析预绑定验证：卡片显示真实标题而非模糊原始串
        let prebound = try AssistantParser.parse("""
        {"reply":"好","actions":[{"type":"set_goal_progress","goal":"k230 板卡","progress":0.5}]}
        """, goals: store.goals, roadmap: store.roadmap)
        #expect(prebound.actions.first?.goalID == store.goals[0].id)
        #expect(prebound.actions.first?.goal == "完成 K230 板卡 PR")
        #expect(prebound.actions.first?.summaryText.contains("完成 K230 板卡 PR") == true)

        // 目标已删时报告建议不标已应用
        let rs = ReportStore(dir: dir.appendingPathComponent("reports2"))
        let suggestion = GoalSuggestion(goalID: UUID(), goalTitle: "已删除目标", suggestedProgress: 0.6, reason: "")
        let report = InspectionReport(summary: "s", grade: "A", learningComment: "", goalSuggestions: [suggestion])
        try rs.save(report)
        let reportCoord = InspectionCoordinator(
            store: store,
            reportStore: rs,
            config: AppConfig(),
            state: RuntimeState(),
            chatFileURL: dir.appendingPathComponent("other-assistant.json"),
            configFileURL: dir.appendingPathComponent("config.json"),
            stateFileURL: dir.appendingPathComponent("state.json"),
            profileFileURL: dir.appendingPathComponent("profile.md"),
            imagesDirURL: dir.appendingPathComponent("images"),
            promptOverrideURL: dir.appendingPathComponent("prompt.md")
        )
        reportCoord.applyGoalSuggestion(suggestion, in: report)
        #expect(reportCoord.latestReport?.state(of: suggestion.id) == .pending)
    }

    // MARK: - M8 In-flight race & targeted rollback

    @Test func invalidDeadlineDoesNotClearExistingDate() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = Store(fileURL: dir.appendingPathComponent("data.json"))
        store.addGoal(title: "G", deadline: Date(timeIntervalSince1970: 1_800_000_000))
        let llm = QueueLLM(["{\"reply\":\"好\",\"actions\":[{\"type\":\"set_goal_deadline\",\"goal\":\"G\",\"deadline\":\"下周三\"}]}"])
        var cfg = AppConfig()
        cfg.llmAPIKey = "sk-test"
        let c = InspectionCoordinator(
            store: store, reportStore: ReportStore(dir: dir.appendingPathComponent("r")), config: cfg, state: RuntimeState(),
            chatFileURL: dir.appendingPathComponent("a.json"), configFileURL: dir.appendingPathComponent("c.json"),
            stateFileURL: dir.appendingPathComponent("s.json"), profileFileURL: dir.appendingPathComponent("p.md"),
            imagesDirURL: dir.appendingPathComponent("img"), promptOverrideURL: dir.appendingPathComponent("pr.md"),
            llmFactory: { _ in llm }
        )
        _ = await c.sendAssistantMessage("改日期")
        let msg = try #require(c.assistantMessages.last)
        let act = try #require(msg.actions?.first)
        c.applyAssistantAction(messageID: msg.id, actionID: act.id)
        #expect(store.goals[0].deadline != nil)
    }

    private final class ClosureLLMWithArgs: LLMCompleting, @unchecked Sendable {
        let body: (String, String) async throws -> String
        init(_ body: @escaping (String, String) async throws -> String) { self.body = body }
        func complete(system: String, user: String, jsonMode: Bool) async throws -> String {
            try await body(system, user)
        }
    }

    private final class ClosureLLM: LLMCompleting, @unchecked Sendable {
        let body: () async throws -> String
        init(_ body: @escaping () async throws -> String) { self.body = body }
        func complete(system: String, user: String, jsonMode: Bool) async throws -> String {
            try await body()
        }
    }

    private func makeLLMCoordinator(
        dir: URL,
        store: Store,
        reportStore: ReportStore,
        llm: any LLMCompleting
    ) throws -> InspectionCoordinator {
        var cfg = AppConfig()
        cfg.llmAPIKey = "sk-test"
        try ConfigStore.save(cfg, to: dir.appendingPathComponent("config.json"))
        return InspectionCoordinator(
            store: store,
            reportStore: reportStore,
            config: cfg,
            state: RuntimeState(),
            chatFileURL: dir.appendingPathComponent("assistant.json"),
            configFileURL: dir.appendingPathComponent("config.json"),
            stateFileURL: dir.appendingPathComponent("state.json"),
            profileFileURL: dir.appendingPathComponent("profile.md"),
            imagesDirURL: dir.appendingPathComponent("images"),
            promptOverrideURL: dir.appendingPathComponent("prompt.md"),
            llmFactory: { _ in llm }
        )
    }

    @Test func failedAssistantRequestKeepsInFlightAppliedSuggestions() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = Store(fileURL: dir.appendingPathComponent("data.json"))
        store.addGoal(title: "G1", deadline: nil)

        let priorAction = AssistantAction(kind: "set_goal_progress", goal: "G1", progress: 0.5)
        let priorMessage = AssistantMessage(role: "assistant", content: "上轮建议", actions: [priorAction])

        // 预置历史建议到 assistant.json 后再构造 Coordinator
        try JSONEncoder.iso.encode([priorMessage]).write(to: dir.appendingPathComponent("assistant.json"))

        var coordinatorRef: InspectionCoordinator?
        let llm = ClosureLLM {
            await MainActor.run {
                guard let c = coordinatorRef else { return }
                c.applyAssistantAction(messageID: priorMessage.id, actionID: priorAction.id)
            }
            throw LLMError.http(500, "server error")
        }
        let c2 = try makeLLMCoordinator(
            dir: dir,
            store: store,
            reportStore: ReportStore(dir: dir.appendingPathComponent("reports")),
            llm: llm
        )
        coordinatorRef = c2
        #expect(c2.assistantMessages.count == 1)

        let ok = await c2.sendAssistantMessage("帮我再改一下")
        #expect(!ok)
        #expect(store.goals[0].progress == 0.5, "请求在途时已应用的目标进度不应被回滚")
        #expect(c2.assistantMessages.count == 1)
        #expect(c2.assistantMessages[0].id == priorMessage.id)
        #expect(c2.assistantMessages[0].actions?.first?.applied == true, "已应用标记不应被整表快照回滚抹掉")
        #expect(c2.assistantError != nil)
    }

    @Test func reportChatReplySavedToOriginalReportWhenLatestSwitchesMidFlight() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let notes = dir.appendingPathComponent("notes")
        try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        let noteFile = notes.appendingPathComponent("new.md")
        try "新笔记".write(to: noteFile, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: noteFile.path)

        let store = Store(fileURL: dir.appendingPathComponent("data.json"))
        let rs = ReportStore(dir: dir.appendingPathComponent("reports"))
        let r1 = InspectionReport(createdAt: Date(timeIntervalSince1970: 1000), summary: "旧报告", grade: "B", learningComment: "")
        try rs.save(r1)

        var cfg = AppConfig()
        cfg.llmAPIKey = "sk-test"
        cfg.repo = notes.path
        try ConfigStore.save(cfg, to: dir.appendingPathComponent("config.json"))

        var coordinatorRef: InspectionCoordinator?
        var ranInspection = false
        let llm = ClosureLLMWithArgs { system, _ in
            if system.contains("分析师") {
                return "{\"summary\":\"新巡检报告\",\"learning_volume\":{\"grade\":\"A\",\"comment\":\"好\"},\"findings\":[],\"goal_updates\":[],\"roadmap_updates\":[]}"
            }
            if !ranInspection {
                ranInspection = true
                if let c = coordinatorRef {
                    await c.runInspectionNow()
                }
            }
            return "{\"reply\":\"这是针对旧报告的回复\",\"actions\":[]}"
        }

        let coordinator = InspectionCoordinator(
            store: store,
            reportStore: rs,
            config: cfg,
            state: RuntimeState(lastInspectionAt: Date().addingTimeInterval(-3600)),
            chatFileURL: dir.appendingPathComponent("assistant.json"),
            configFileURL: dir.appendingPathComponent("config.json"),
            stateFileURL: dir.appendingPathComponent("state.json"),
            profileFileURL: dir.appendingPathComponent("profile.md"),
            imagesDirURL: dir.appendingPathComponent("images"),
            promptOverrideURL: dir.appendingPathComponent("prompt.md"),
            llmFactory: { _ in llm }
        )
        coordinatorRef = coordinator
        #expect(coordinator.latestReport?.id == r1.id)

        let ok = await coordinator.sendChatMessage("追问旧报告")
        #expect(ok)
        #expect(ranInspection)
        #expect(coordinator.latestReport?.summary == "新巡检报告", "新巡检报告正常展示，不被旧对话强行切回")

        let oldSaved = try #require(rs.all().first(where: { $0.id == r1.id }))
        #expect(oldSaved.chatHistory?.count == 2)
        #expect(oldSaved.chatHistory?.last?.content.contains("这是针对旧报告的回复") == true)
        #expect(coordinator.chatError != nil)
    }

    // MARK: - Context window & applyTodoPlan

    @Test func promptHistoryUsesSlidingWindow() {
        let history = (0..<30).map { AssistantMessage(role: "user", content: "消息编号\($0)") }
        let prompt = AssistantPromptBuilder.user(goals: [], roadmap: nil, todos: [], history: history)
        #expect(prompt.contains("消息编号29"))
        #expect(prompt.contains("消息编号10"))
        #expect(!prompt.contains("消息编号9\n"))
        #expect(prompt.contains("更早的 10 条"))
    }

    @Test func todoPlanImportEndToEnd() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = Store(fileURL: dir.appendingPathComponent("data.json"))
        store.addTodo(title: "已有待办")
        let llm = ClosureLLM {
            "{\"summary\":\"s\",\"todos\":[{\"title\":\"新任务A\",\"minutes\":30},{\"title\":\"已有待办\",\"minutes\":20},{\"title\":\"新任务B\",\"minutes\":15}]}"
        }
        let coordinator = try makeLLMCoordinator(
            dir: dir,
            store: store,
            reportStore: ReportStore(dir: dir.appendingPathComponent("reports")),
            llm: llm
        )
        await coordinator.runTodoPlan(freeMinutes: 60, prompt: "")
        #expect(coordinator.todoPlan?.items.count == 3)
        coordinator.applyTodoPlan()
        #expect(store.todos.filter { $0.title == "新任务A" }.count == 1)
        #expect(store.todos.filter { $0.title == "已有待办" }.count == 1)
        #expect(store.todos.count == 3)
        #expect(coordinator.todoPlan == nil)
        #expect(coordinator.planMessage == "已导入 2 项待办")
    }

    // MARK: - LLMClient protocol & error semantics (URLProtocol stub)

    @Test func llmClientValidatesURLAndParsesFinishReason() async throws {
        let key = UUID().uuidString
        let path = "/\(key)/chat/completions"
        URLProtocolStub.register(path: path, entries: [
            .json(200, "{\"choices\":[{\"finish_reason\":\"length\",\"message\":{\"content\":\"{\\\"summary\\\":\"}}]}"),
            .json(200, "{\"choices\":[{\"finish_reason\":\"stop\",\"message\":{\"content\":\"   \"}}]}"),
            .json(200, "{\"choices\":[{\"finish_reason\":\"stop\",\"message\":{\"content\":null,\"refusal\":\"blocked image\"}}]}"),
            .json(429, "{\"error\":\"rate limited\"}", headers: ["Retry-After": "0.1"]),
            .json(200, "{\"choices\":[{\"finish_reason\":\"stop\",\"message\":{\"content\":\"{\\\"ok\\\":true}\"}}]}"),
        ])

        let badClient = DeepSeekClient(baseURL: "api.deepseek.com", apiKey: "sk", model: "deepseek-flash", session: URLProtocolStub.makeSession())
        do {
            _ = try await badClient.complete(system: "", user: "hi", jsonMode: true)
            Issue.record("Expected badURL for missing scheme")
        } catch LLMError.badURL {
            // expected
        }

        let client = DeepSeekClient(baseURL: "https://stub.test/\(key)/", apiKey: "sk", model: "deepseek-flash", session: URLProtocolStub.makeSession())

        do {
            _ = try await client.complete(system: "", user: "hi", jsonMode: true)
            Issue.record("Expected outputLimit for finish_reason length")
        } catch LLMError.outputLimit {
            // expected
        }

        do {
            _ = try await client.complete(system: "", user: "hi", jsonMode: true)
            Issue.record("Expected invalidResponse for all-space content")
        } catch LLMError.invalidResponse {
            // expected
        }

        do {
            _ = try await client.complete(system: "", user: "hi", jsonMode: true)
            Issue.record("Expected contentFiltered for refusal")
        } catch LLMError.contentFiltered {
            // expected
        }

        // 429 自动退避重试一次后成功（且 baseURL 带尾斜杠不会重复拼路径）
        let ok = try await client.complete(system: "", user: "hi", jsonMode: true)
        #expect(ok.contains("\"ok\":true"))
    }
}

private extension JSONEncoder {
    static var iso: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }
}
