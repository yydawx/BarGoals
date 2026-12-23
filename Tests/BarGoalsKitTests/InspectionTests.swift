import Foundation
import Testing
@testable import BarGoalsKit

struct InspectionTests {
    // MARK: - Config

    @Test func configDefaultsAndRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bg-cfg-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("config.json")

        var c = AppConfig()
        c.repo = "me/notes"
        c.llmAPIKey = "sk-test"
        c.inspectHour = 7
        c.inspectMinute = 5
        try ConfigStore.save(c, to: url)
        #expect(ConfigStore.load(from: url) == c)

        // 部分字段缺失 → 其余用默认值
        try Data("{\"repo\":\"a/b\"}".utf8).write(to: url)
        let partial = ConfigStore.load(from: url)
        #expect(partial.repo == "a/b")
        #expect(partial.branch == "main")
        #expect(partial.llmModel == "deepseek-flash")
        #expect(partial.llmBaseURL == "https://api.deepseek.com")
        #expect(!partial.isInspectionConfigured)
    }

    // MARK: - Scheduler

    @Test func schedulerDueLogic() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        func make(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int) -> Date {
            cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
        }
        func due(_ now: Date, _ last: Date?) -> Bool {
            InspectionScheduler.isDue(now: now, lastInspectionAt: last, hour: 22, minute: 30, calendar: cal)
        }
        let before = make(2026, 12, 21, 22, 29)
        let at = make(2026, 12, 21, 22, 30)
        let after = make(2026, 12, 21, 23, 0)
        let yesterday = make(2026, 12, 20, 23, 0)
        let earlierToday = make(2026, 12, 21, 9, 0)

        #expect(!due(before, nil))
        #expect(due(at, nil))
        #expect(due(after, yesterday))
        #expect(due(after, earlierToday))
        #expect(!due(after, after))
    }

    // MARK: - GitHub parsing

    @Test func parseCompareFixture() throws {
        let json = """
        {"commits":[{"sha":"abc123","commit":{"message":"feat: note\\n\\ndetail","author":{"date":"2026-12-20T10:00:00Z"}}}],
         "files":[{"filename":"zephyr/notes.md","additions":12,"deletions":3,"status":"modified"},{"filename":"README.md"}]}
        """
        let result = try GitHubClient.parseCompare(Data(json.utf8))
        #expect(result.commits.count == 1)
        #expect(result.commits[0].sha == "abc123")
        #expect(result.commits[0].message.hasPrefix("feat: note"))
        #expect(result.commits[0].date != nil)
        #expect(result.files.count == 2)
        #expect(result.files[0].additions == 12)
        #expect(result.files[0].deletions == 3)
        #expect(result.files[1].additions == 0)
    }

    @Test func parseCommitsFixture() throws {
        let json = """
        [{"sha":"s1","commit":{"message":"docs: week 1","author":{"date":"2026-12-20T10:00:00Z"}}},
         {"sha":"s2","commit":{"message":"docs: week 2","author":{"date":"2026-12-21T10:00:00Z"}}}]
        """
        let commits = try GitHubClient.parseCommits(Data(json.utf8))
        #expect(commits.map(\.sha) == ["s1", "s2"])
        #expect(commits[1].message == "docs: week 2")
        #expect(commits[0].date != nil)
    }

    // MARK: - Report parsing

    @MainActor
    @Test func reportParserMapsSuggestions() throws {
        let goal = Goal(title: "完成 K230 PR", deadline: nil)
        let item = RoadmapItem(title: "跑通 hello world")
        let roadmap = Roadmap(title: "Zephyr", stages: [RoadmapStage(title: "基础", items: [item])])
        let reply = """
        ```json
        {"summary":"本周稳步推进","learning_volume":{"grade":"B+","comment":"提交集中在笔记整理"},
         "findings":["保持每天记笔记"],
         "goal_updates":[{"goal":"完成 k230 pr","suggested_progress":1.7,"reason":"已有 PR 草稿"},{"goal":"不存在的目标","suggested_progress":0.5}],
         "roadmap_updates":[{"stage":"基础","item":"跑通 hello world","suggested_done":true,"reason":"笔记里有完整记录"}]}
        ```
        """
        let parsed = try ReportParser.parse(reply, goals: [goal], roadmap: roadmap)
        #expect(parsed.summary == "本周稳步推进")
        #expect(parsed.grade == "B+")
        #expect(parsed.comment == "提交集中在笔记整理")
        #expect(parsed.findings == ["保持每天记笔记"])
        #expect(parsed.goalSuggestions.count == 1)
        #expect(parsed.goalSuggestions[0].goalID == goal.id)
        #expect(parsed.goalSuggestions[0].suggestedProgress == 1.0)
        #expect(parsed.roadmapSuggestions.count == 1)
        #expect(parsed.roadmapSuggestions[0].itemID == item.id)
        #expect(parsed.roadmapSuggestions[0].suggestedDone)
    }

    @Test func reportParserRejectsGarbage() {
        #expect(throws: (any Error).self) {
            _ = try ReportParser.parse("not json at all", goals: [], roadmap: nil)
        }
    }

    @Test func reportParserAcceptsSchemaDrift() throws {
        let goal = Goal(title: "完成 InfiniTensor 先导作业", deadline: nil)
        let roadmap = Roadmap(title: "R", stages: [
            RoadmapStage(title: "阶段一", items: [RoadmapItem(title: "环境搭建")]),
        ])
        let reply = """
        {"summary":"需要加速","recent_learning_volume":{"rating":"极低","evidence":["目标进度均为0%","没有笔记"]},
         "risk_level":"高","key_risks":["时间紧"],
         "goal_progress_advice":[{"goal":"完成 InfiniTensor 先导作业","progress":"60%","advice":"每天记录"}],
         "roadmap_updates":[{"stage":"阶段一","item":"环境搭建","done":"true"}]}
        """
        let parsed = try ReportParser.parse(reply, goals: [goal], roadmap: roadmap)
        #expect(parsed.summary == "需要加速")
        #expect(parsed.grade == "极低")
        #expect(parsed.comment == "目标进度均为0%；没有笔记")
        #expect(parsed.findings == ["时间紧"])
        #expect(parsed.goalSuggestions.count == 1)
        #expect(parsed.goalSuggestions.first?.suggestedProgress == 0.6)
        #expect(parsed.goalSuggestions.first?.reason == "每天记录")
        #expect(parsed.roadmapSuggestions.count == 1)
        #expect(parsed.roadmapSuggestions.first?.suggestedDone == true)
    }

    @Test func titleMatchNormalizes() {
        let titles = ["完成 K230 PR", "通过科目三"]
        #expect(TitleMatch.index(of: "完成k230 pr", in: titles) == 0)
        #expect(TitleMatch.index(of: "  通过科目三 ", in: titles) == 1)
        #expect(TitleMatch.index(of: "科目三", in: titles) == 1)
        #expect(TitleMatch.index(of: "不存在", in: titles) == nil)
    }

    // MARK: - Import

    @MainActor
    @Test func importPlanAndApplyIdempotent() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bg-imp-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("data.json")
        let store = Store(fileURL: fileURL)
        store.addGoal(title: "完成 K230 PR", deadline: nil)

        let specJSON = """
        {"goals":[{"title":"完成 K230 PR","deadline":"2027-01-15"},{"title":"通过科目三","deadline":null}],
         "roadmap":{"title":"Zephyr 入门","stages":[{"title":"基础","items":[{"title":"环境搭建"},{"title":"hello world"}]}]}}
        """
        let spec = try ImportParser.parse(specJSON)
        let plan = ImportMerger.makePlan(spec: spec, goals: store.sortedGoals(), roadmap: store.roadmap)
        #expect(plan.goalAdds.map(\.title) == ["通过科目三"])
        #expect(plan.goalDeadlineUpdates.count == 1)
        #expect(plan.stageAdds.count == 1)
        #expect(plan.hasChanges)

        store.applyImportPlan(plan)
        #expect(store.goals.count == 2)
        #expect(store.goals.first(where: { $0.title == "完成 K230 PR" })?.deadline != nil)
        #expect(store.roadmap?.title == "Zephyr 入门")
        #expect(store.roadmap?.stages.first?.items.map(\.title) == ["环境搭建", "hello world"])

        // 勾选一项后再次导入：不覆盖已完成状态、不重复创建
        let firstItem = store.roadmap!.stages[0].items[0]
        store.setRoadmapItemDone(id: firstItem.id, done: true)
        let plan2 = ImportMerger.makePlan(spec: spec, goals: store.sortedGoals(), roadmap: store.roadmap)
        #expect(!plan2.hasChanges)
        store.applyImportPlan(plan2)
        #expect(store.roadmap?.stages[0].items[0].isDone == true)
        #expect(store.roadmap?.stages[0].items.count == 2)

        // 已有阶段追加新条目
        let spec3 = ImportSpec(
            goals: nil,
            roadmap: ImportRoadmapSpec(title: nil, stages: [ImportStageSpec(title: "基础", items: [ImportItemSpec(title: "GPIO 点灯")])])
        )
        let plan3 = ImportMerger.makePlan(spec: spec3, goals: store.sortedGoals(), roadmap: store.roadmap)
        #expect(plan3.itemAdds.count == 1)
        store.applyImportPlan(plan3)
        #expect(store.roadmap?.stages[0].items.map(\.title) == ["环境搭建", "hello world", "GPIO 点灯"])

        // 持久化 round trip（createdAt 亚秒精度经 ISO8601 落盘会丢，按字段比较）
        let reloaded = Store(fileURL: fileURL)
        #expect(reloaded.roadmap == store.roadmap)
        #expect(reloaded.goals.map(\.title) == store.goals.map(\.title))
        #expect(reloaded.goals.map(\.deadline) == store.goals.map(\.deadline))
        #expect(reloaded.goals.map(\.progress) == store.goals.map(\.progress))
    }

    // MARK: - Report store

    @Test func reportStoreSaveListPrune() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bg-rep-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let rs = ReportStore(dir: dir)
        let r1 = InspectionReport(createdAt: Date(timeIntervalSince1970: 1000), summary: "old", grade: "C", learningComment: "")
        let r2 = InspectionReport(createdAt: Date(timeIntervalSince1970: 2000), summary: "new", grade: "A", learningComment: "ok")
        try rs.save(r1)
        try rs.save(r2)
        #expect(rs.latest()?.summary == "new")
        #expect(rs.all().count == 2)
        rs.prune(keep: 1)
        #expect(rs.all().count == 1)
        #expect(rs.latest()?.id == r2.id)

        var updated = r2
        let sid = UUID()
        updated.markApplied(sid)
        try rs.save(updated)
        #expect(rs.latest()?.appliedSuggestionIDs == [sid])
        #expect(rs.latest()?.state(of: sid) == .applied)
    }

    // MARK: - Metrics & prompt

    @Test func metricsAndPromptContainKeyData() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let d1 = Date(timeIntervalSince1970: 1_800_000_000)
        let commits = [
            GitHubCommit(sha: "a", message: "feat: zephyr notes", date: d1),
            GitHubCommit(sha: "b", message: "docs: more", date: d1.addingTimeInterval(3600)),
            GitHubCommit(sha: "c", message: "fix: typo", date: d1.addingTimeInterval(24 * 3600)),
        ]
        let files = [
            GitHubFileChange(filename: "zephyr/k1/notes.md", additions: 10, deletions: 2),
            GitHubFileChange(filename: "README.md", additions: 5, deletions: 0),
            GitHubFileChange(filename: "img/photo.png", additions: 0, deletions: 0),
        ]
        let metrics = InspectionContextBuilder.metrics(
            commits: commits,
            files: files,
            firstRun: true,
            now: d1.addingTimeInterval(48 * 3600),
            calendar: cal
        )
        #expect(metrics.commits == 3)
        #expect(metrics.activeDays == 2)
        #expect(metrics.additions == 15)
        #expect(metrics.deletions == 2)
        #expect(metrics.filesChanged == 3)
        #expect(metrics.topPaths.contains { $0.contains("zephyr/k1") })

        #expect(InspectionContextBuilder.candidateExcerptPaths(files: files, limit: 5) == ["zephyr/k1/notes.md", "README.md"])

        let goal = Goal(title: "完成 K230 PR", deadline: nil, progress: 0.5)
        let prompt = PromptBuilder.inspectionUser(
            now: d1,
            goals: [goal],
            roadmap: nil,
            metrics: metrics,
            commits: commits,
            files: files,
            excerpts: [FileExcerpt(path: "README.md", text: "# hi")],
            lookbackDays: 7
        )
        #expect(prompt.contains("完成 K230 PR"))
        #expect(prompt.contains("feat: zephyr notes"))
        #expect(prompt.contains("README.md"))
        #expect(prompt.contains("goal_updates"))
    }

    @Test func inspectionPromptIncludesProfileRoadmapProgressAndAllTodos() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let roadmap = Roadmap(title: "学习路线", stages: [
            RoadmapStage(title: "阶段一", items: [
                RoadmapItem(title: "环境搭建", isDone: true),
                RoadmapItem(title: "算子练习", isDone: false),
            ]),
        ])
        let todos = [
            Todo(
                title: "完成先导作业",
                isDone: true,
                createdAt: now.addingTimeInterval(-3 * 86400),
                completedAt: now.addingTimeInterval(-86400)
            ),
            Todo(title: "复习缓存知识", isDone: false, createdAt: now.addingTimeInterval(-2 * 86400)),
            Todo(
                title: "整理笔记",
                isDone: true,
                createdAt: now.addingTimeInterval(-10 * 86400),
                completedAt: now.addingTimeInterval(-8 * 86400)
            ),
        ]
        let prompt = PromptBuilder.inspectionUser(
            now: now,
            goals: [Goal(title: "完成训练营", progress: 0.2)],
            roadmap: roadmap,
            todos: todos,
            profile: "本科生，晚上有课，每天可投入 2 小时",
            metrics: InspectionMetrics(),
            commits: [],
            files: [],
            excerpts: [],
            lookbackDays: 1
        )
        #expect(prompt.contains("## 用户档案"))
        #expect(prompt.contains("本科生，晚上有课，每天可投入 2 小时"))
        #expect(prompt.contains("阶段「阶段一」（已完成 1/2）"))
        #expect(prompt.contains("[x] 环境搭建"))
        #expect(prompt.contains("[ ] 算子练习"))
        #expect(prompt.contains("共 3 项：已完成 2 项，未完成 1 项（最近 7 天完成 1 项）"))
        #expect(prompt.contains("- [x] 完成先导作业（完成于 "))
        #expect(prompt.contains("- [ ] 复习缓存知识（创建于 "))
        #expect(prompt.contains("- [x] 整理笔记（完成于 "))
        #expect(prompt.contains("综合评估每个现有目标的完成进度"))
        // 已完成按完成时间倒序：最近的在前
        let recent = try #require(prompt.range(of: "完成先导作业"))
        let older = try #require(prompt.range(of: "整理笔记"))
        #expect(recent.lowerBound < older.lowerBound)
    }

    // MARK: - Legacy data compatibility

    @MainActor
    @Test func loadsLegacyDataWithoutRoadmap() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bg-legacy-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fileURL = dir.appendingPathComponent("data.json")
        let json = "{\"todos\":[{\"id\":\"\(UUID().uuidString)\",\"title\":\"x\",\"isDone\":false,\"createdAt\":\"2027-01-15T08:00:00Z\"}],\"goals\":[]}"
        try Data(json.utf8).write(to: fileURL)
        let store = Store(fileURL: fileURL)
        #expect(store.todos.count == 1)
        #expect(store.roadmap == nil)
    }


    @Test func chatPromptContainsReportAndHistory() {
        let goal = Goal(title: "完成 K230 PR", deadline: nil, progress: 0.5)
        let report = InspectionReport(
            createdAt: Date(timeIntervalSince1970: 1_800_000_000),
            summary: "本周推进良好",
            grade: "B+",
            learningComment: "稳定提交",
            findings: ["补测试"],
            metrics: InspectionMetrics(commits: 3, activeDays: 2, additions: 100, deletions: 5, filesChanged: 4, topPaths: ["zephyr/k1（3 个文件）"], firstRun: false),
            goalSuggestions: [GoalSuggestion(goalID: goal.id, goalTitle: goal.title, suggestedProgress: 0.7, reason: "有提交")],
            chatHistory: [
                ChatMessage(role: "user", content: "这周我在忙比赛"),
                ChatMessage(role: "assistant", content: "了解，那笔记少可以理解"),
                ChatMessage(role: "user", content: "接下来怎么补？")
            ]
        )
        let prompt = ChatPromptBuilder.user(report: report, goals: [goal], roadmap: nil, history: report.chatHistory ?? [])
        #expect(prompt.contains("本周推进良好"))
        #expect(prompt.contains("学习量：B+"))
        #expect(prompt.contains("完成 K230 PR | 无 | 50%"))
        #expect(prompt.contains("这周我在忙比赛"))
        #expect(prompt.contains("接下来怎么补？"))
        #expect(prompt.contains("补测试"))
        #expect(prompt.contains("set_item_note"))
        #expect(prompt.contains("actions"))
    }

    @Test func reportChatHistoryPersists() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bg-chat-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let rs = ReportStore(dir: dir)
        var r = InspectionReport(summary: "s", grade: "A", learningComment: "c")
        r.chatHistory = [ChatMessage(role: "user", content: "hi"), ChatMessage(role: "assistant", content: "hello")]
        try rs.save(r)
        let reloaded = rs.latest()
        #expect(reloaded?.chatHistory?.map(\.content) == ["hi", "hello"])
        #expect(reloaded?.chatHistory?.first?.role == "user")
    }
    @Test func promptsIncludeRoadmapItemNotes() {
        let note = "验收标准：集成 Google Benchmark"
        let roadmap = Roadmap(title: "R", stages: [
            RoadmapStage(title: "阶段一", items: [RoadmapItem(title: "建立 EdgeComputeLab", note: note)]),
        ])
        let insp = PromptBuilder.inspectionUser(
            now: Date(),
            goals: [],
            roadmap: roadmap,
            metrics: InspectionMetrics(),
            commits: [],
            files: [],
            excerpts: [],
            lookbackDays: 1
        )
        #expect(insp.contains(note))
        #expect(insp.contains("## 用户档案"))
        #expect(insp.contains("## 个人待办完成情况（全部）"))
        let chat = ChatPromptBuilder.user(
            report: InspectionReport(summary: "s", grade: "A", learningComment: "c"),
            goals: [],
            roadmap: roadmap,
            history: []
        )
        #expect(chat.contains(note))
    }

    @MainActor
    @Test func importPreservesItemNotes() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bg-note-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = Store(fileURL: dir.appendingPathComponent("data.json"))
        let spec = ImportSpec(
            goals: nil,
            roadmap: ImportRoadmapSpec(title: "R", stages: [
                ImportStageSpec(title: "阶段一", items: [
                    ImportItemSpec(title: "建立 EdgeComputeLab 个人学习仓库", note: " 验收标准：集成 Google Benchmark；编写浮点正确性测试 "),
                ]),
            ])
        )
        let plan = ImportMerger.makePlan(spec: spec, goals: [], roadmap: nil)
        #expect(plan.stageAdds[0].items[0].note?.hasPrefix("验收标准") == true)
        store.applyImportPlan(plan)
        #expect(store.roadmap?.stages[0].items[0].note == "验收标准：集成 Google Benchmark；编写浮点正确性测试")

        let spec2 = ImportSpec(
            goals: nil,
            roadmap: ImportRoadmapSpec(title: nil, stages: [
                ImportStageSpec(title: "阶段一", items: [ImportItemSpec(title: "新条目", note: "备注A")]),
            ])
        )
        let plan2 = ImportMerger.makePlan(spec: spec2, goals: [], roadmap: store.roadmap)
        #expect(plan2.itemAdds[0].note == "备注A")
        store.applyImportPlan(plan2)
        #expect(store.roadmap?.stages[0].items.last?.note == "备注A")

        // 已有条目无 note：重导时带上 note → 更新备注而非新建
        let spec3 = ImportSpec(
            goals: nil,
            roadmap: ImportRoadmapSpec(title: nil, stages: [
                ImportStageSpec(title: "阶段一", items: [ImportItemSpec(title: "新条目", note: "补充验收标准")]),
            ])
        )
        let plan3 = ImportMerger.makePlan(spec: spec3, goals: [], roadmap: store.roadmap)
        #expect(plan3.itemAdds.isEmpty)
        #expect(plan3.itemNoteUpdates.count == 1)
        #expect(plan3.itemNoteUpdates[0].note == "补充验收标准")
        store.applyImportPlan(plan3)
        #expect(store.roadmap?.stages[0].items.count == 2)
        #expect(store.roadmap?.stages[0].items.last?.note == "补充验收标准")

        // 相同 note 再导入：无变化
        let plan4 = ImportMerger.makePlan(spec: spec3, goals: [], roadmap: store.roadmap)
        #expect(!plan4.hasChanges)
    }
}
