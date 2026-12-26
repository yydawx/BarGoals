import Foundation
import Testing
@testable import BarGoalsKit

@MainActor
struct SafetyRegressionTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bg-safety-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func posixMode(_ url: URL) throws -> Int {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs[.posixPermissions] as? NSNumber)?.intValue ?? -1
    }

    @Test func configSaveIs0600FromFirstWriteAndSurvivesOverwrite() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("config.json")
        var c = AppConfig()
        c.llmAPIKey = "sk-secret"
        c.githubToken = "gh-secret"

        try ConfigStore.save(c, to: url)
        #expect(try posixMode(url) == 0o600)
        #expect(try ConfigStore.loadChecked(from: url) == c)

        c.inspectHour = 7
        try ConfigStore.save(c, to: url)
        #expect(try posixMode(url) == 0o600)

        // 手建成 0644 的文件在 loadChecked 时自动修正权限
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        _ = try ConfigStore.loadChecked(from: url)
        #expect(try posixMode(url) == 0o600)
    }

    @Test func corruptConfigThrowsInsteadOfReturningEmptyKeysAndOverwriting() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("config.json")
        try Data("{\"llmAPIKey\":\"sk-keep\",\"inspectHour\":22}".utf8).write(to: url)
        #expect(try ConfigStore.loadChecked(from: url).llmAPIKey == "sk-keep")

        // 数字写成字符串可以容错，整个 JSON 坏掉则抛错
        try Data("{\"llmAPIKey\":\"sk-keep\",\"inspectHour\":\"23\"}".utf8).write(to: url)
        #expect(try ConfigStore.loadChecked(from: url).inspectHour == 23)

        try Data("{\"llmAPIKey\": \"sk-keep\", bad}".utf8).write(to: url)
        #expect(throws: (any Error).self) {
            _ = try ConfigStore.loadChecked(from: url)
        }

        let store = Store(fileURL: dir.appendingPathComponent("data.json"))
        var good = AppConfig()
        good.llmAPIKey = "sk-keep"
        good.repo = "me/notes"
        let coordinator = InspectionCoordinator(
            store: store,
            reportStore: ReportStore(dir: dir.appendingPathComponent("reports")),
            config: good,
            state: RuntimeState(),
            chatFileURL: dir.appendingPathComponent("assistant.json"),
            configFileURL: url,
            stateFileURL: dir.appendingPathComponent("state.json"),
            profileFileURL: dir.appendingPathComponent("profile.md"),
            imagesDirURL: dir.appendingPathComponent("images"),
            promptOverrideURL: dir.appendingPathComponent("prompt.md")
        )
        coordinator.reloadConfigFromDiskIfChanged()
        #expect(coordinator.config.llmAPIKey == "sk-keep")
        #expect(coordinator.loadConfigDraft().llmAPIKey == "sk-keep")

        // 写盘失败时 saveConfig 抛错且内存配置保持不变
        let invalidTarget = dir.appendingPathComponent("as-directory")
        try FileManager.default.createDirectory(at: invalidTarget, withIntermediateDirectories: true)
        let blockedCoordinator = InspectionCoordinator(
            store: store,
            reportStore: ReportStore(dir: dir.appendingPathComponent("reports")),
            config: good,
            state: RuntimeState(),
            chatFileURL: dir.appendingPathComponent("assistant.json"),
            configFileURL: invalidTarget,
            stateFileURL: dir.appendingPathComponent("state.json"),
            profileFileURL: dir.appendingPathComponent("profile.md"),
            imagesDirURL: dir.appendingPathComponent("images"),
            promptOverrideURL: dir.appendingPathComponent("prompt.md")
        )
        var changed = good
        changed.llmAPIKey = "sk-new"
        #expect(throws: (any Error).self) {
            try blockedCoordinator.saveConfig(changed)
        }
        #expect(blockedCoordinator.config.llmAPIKey == "sk-keep")
    }

    @MainActor
    @Test func storeInitDoesNotWriteFileAndLossyDecodeKeepsValidRows() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("data.json")
        let fresh = Store(fileURL: fileURL)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
        #expect(fresh.todos.isEmpty)

        let good1 = "{\"id\":\"\(UUID().uuidString)\",\"title\":\"好待办1\",\"isDone\":false,\"createdAt\":\"2027-01-15T08:00:00Z\"}"
        let good2 = "{\"id\":\"\(UUID().uuidString)\",\"title\":\"好待办2\",\"isDone\":false,\"createdAt\":\"2027-01-15T08:00:00Z\"}"
        let bad = "{\"title\":123}"
        let json = "{\"todos\":[\(good1),\(bad),\(good2)]}"
        try Data(json.utf8).write(to: fileURL)

        let store = Store(fileURL: fileURL)
        #expect(store.todos.map(\.title) == ["好待办1", "好待办2"])
        #expect(store.goals.isEmpty)
        #expect(FileManager.default.fileExists(atPath: fileURL.path))

        store.addTodo(title: "新增")
        let reloaded = Store(fileURL: fileURL)
        #expect(reloaded.todos.count == 3)
    }

    @Test func concurrentGUIToCLIEditsMergeWithoutLosingEitherSide() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fileURL = dir.appendingPathComponent("data.json")
        let guiStore = Store(fileURL: fileURL)
        guiStore.addTodo(title: "初始待办")

        // 模拟另一个进程（CLI）在 GUI 持有旧内存期间写入新目标与新待办
        Store.updateOnDisk(at: fileURL) { cliStore in
            cliStore.addGoal(title: "CLI 新增目标", deadline: nil)
            cliStore.addTodo(title: "CLI 新增待办")
        }

        // GUI 仍基于自己内存里的初始待办做一次勾选，落盘时应三路合并而非整文件覆盖
        let firstID = try #require(guiStore.todos.first?.id)
        guiStore.toggleTodo(id: firstID)

        let merged = Store(fileURL: fileURL)
        #expect(merged.goals.map(\.title) == ["CLI 新增目标"])
        #expect(Set(merged.todos.map(\.title)) == Set(["初始待办", "CLI 新增待办"]))
        #expect(merged.todos.first(where: { $0.title == "初始待办" })?.isDone == true)

        // GUI 触发外部变更重载也能看到 CLI 写入
        Store.updateOnDisk(at: fileURL) { cliStore in
            cliStore.addGoal(title: "CLI 第二个目标", deadline: nil)
        }
        guiStore.reloadFromDiskIfChanged()
        #expect(guiStore.goals.count == 2)
    }

    @Test func stateStoreUpdateOnlyTouchesSpecifiedFields() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("state.json")
        try StateStore.save(RuntimeState(lastCheckedSHA: "oldSHA", lastInspectionAt: Date(timeIntervalSince1970: 100), lastImportAt: Date(timeIntervalSince1970: 50)), to: url)

        _ = try StateStore.update(to: url) { $0.lastImportAt = Date(timeIntervalSince1970: 200) }
        let afterImport = StateStore.load(from: url)
        #expect(afterImport.lastImportAt == Date(timeIntervalSince1970: 200))
        #expect(afterImport.lastInspectionAt == Date(timeIntervalSince1970: 100))
        #expect(afterImport.lastCheckedSHA == "oldSHA")

        _ = try StateStore.update(to: url) { $0.lastInspectionAt = Date(timeIntervalSince1970: 300) }
        #expect(StateStore.load(from: url).lastImportAt == Date(timeIntervalSince1970: 200))
    }

    @Test func applyImportPlanReplayIsIdempotentAndMergesIntoExistingStage() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = Store(fileURL: dir.appendingPathComponent("data.json"))
        store.addGoal(title: "已有目标", deadline: nil)

        let spec = ImportSpec(
            goals: [ImportGoalSpec(title: "已有目标", deadline: nil), ImportGoalSpec(title: "新目标", deadline: nil)],
            roadmap: ImportRoadmapSpec(title: nil, stages: [
                ImportStageSpec(title: "阶段一", items: [ImportItemSpec(title: "条目1", done: nil, note: nil)]),
            ])
        )
        let plan = ImportMerger.makePlan(spec: spec, goals: store.goals, roadmap: store.roadmap)
        store.applyImportPlan(plan)
        let goalCount = store.goals.count
        let itemCount = store.roadmap?.stages.flatMap(\.items).count

        // 同一 plan 直接重放第二次：不再新增任何重复项
        store.applyImportPlan(plan)
        #expect(store.goals.count == goalCount)
        #expect(store.roadmap?.stages.flatMap(\.items).count == itemCount)

        // 预览后别处先建了同名阶段：应用时合并条目而不是整段丢弃
        store.addRoadmapItem(stageTitle: "阶段二", title: "已有条目")
        let spec2 = ImportSpec(
            goals: nil,
            roadmap: ImportRoadmapSpec(title: nil, stages: [
                ImportStageSpec(title: "阶段二", items: [ImportItemSpec(title: "后补条目", done: nil, note: nil)]),
            ])
        )
        let plan2 = ImportMerger.makePlan(spec: spec2, goals: store.goals, roadmap: store.roadmap)
        _ = store.applyImportPlan(plan2)
        let stage2 = try #require(store.roadmap?.stages.first { $0.title == "阶段二" })
        #expect(stage2.items.map(\.title) == ["已有条目", "后补条目"])
    }

    @Test func reportStorePruneCleansUndecodableFilesAndUpdateMerges() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let rs = ReportStore(dir: dir)
        let old = InspectionReport(createdAt: Date(timeIntervalSince1970: 1000), summary: "old", grade: "B", learningComment: "")
        let new = InspectionReport(createdAt: Date(timeIntervalSince1970: 2000), summary: "new", grade: "A", learningComment: "")
        try rs.save(old)
        try rs.save(new)

        let badURL = dir.appendingPathComponent("broken.json")
        try Data("{bad".utf8).write(to: badURL)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 500)], ofItemAtPath: badURL.path)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".json") }.count == 3)

        rs.prune(keep: 1)
        #expect(!FileManager.default.fileExists(atPath: badURL.path))
        #expect(rs.all().count == 1)
        #expect(rs.latest()?.id == new.id)

        try rs.update(id: new.id) { r in
            r.chatHistory = (r.chatHistory ?? []) + [ChatMessage(role: "user", content: "from CLI")]
        }
        #expect(rs.latest()?.chatHistory?.count == 1)
    }

    @Test func autoInspectionBackoffSchedule() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let base = cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 22, minute: 30))!
        let lastGood = base.addingTimeInterval(-24 * 3600)

        func due(_ nowOffset: TimeInterval, failures: Int, attemptOffset: TimeInterval = 0) -> Bool {
            InspectionScheduler.isAutoDue(
                now: base.addingTimeInterval(nowOffset),
                lastInspectionAt: lastGood,
                lastInspectionAttemptAt: base.addingTimeInterval(attemptOffset),
                inspectionFailureCount: failures,
                hour: 22,
                minute: 30,
                calendar: cal
            )
        }
        #expect(due(0, failures: 0, attemptOffset: -3600))
        #expect(!due(60, failures: 1))
        #expect(due(300, failures: 1))
        #expect(!due(600, failures: 2))
        #expect(due(900, failures: 2))
        #expect(!due(2000, failures: 3))
        #expect(due(3600, failures: 3))
        // 第 4 次失败后当天不再自动重试
        #expect(!due(7200, failures: 4))
        // 下一排班日重新允许
        #expect(due(24 * 3600, failures: 4))
    }

    private final class StubLLM: LLMCompleting, @unchecked Sendable {
        var reply: String
        var callCount = 0
        init(reply: String) { self.reply = reply }
        func complete(system: String, user: String, jsonMode: Bool) async throws -> String {
            callCount += 1
            return reply
        }
    }

    private func makeCoordinator(
        dir: URL,
        store: Store,
        reportStore: ReportStore,
        repoPath: String,
        lastInspectionAt: Date?,
        llm: any LLMCompleting
    ) throws -> InspectionCoordinator {
        var config = AppConfig()
        config.repo = repoPath
        config.llmAPIKey = "sk-test"
        let configURL = dir.appendingPathComponent("config.json")
        let stateURL = dir.appendingPathComponent("state.json")
        try ConfigStore.save(config, to: configURL)
        try StateStore.save(RuntimeState(lastInspectionAt: lastInspectionAt), to: stateURL)
        let persistedState = StateStore.load(from: stateURL)
        return InspectionCoordinator(
            store: store,
            reportStore: reportStore,
            config: config,
            state: persistedState,
            chatFileURL: dir.appendingPathComponent("assistant.json"),
            configFileURL: configURL,
            stateFileURL: stateURL,
            profileFileURL: dir.appendingPathComponent("profile.md"),
            imagesDirURL: dir.appendingPathComponent("images"),
            promptOverrideURL: dir.appendingPathComponent("prompt.md"),
            llmFactory: { _ in llm }
        )
    }

    @Test func skippedInspectionKeepsExistingReportAndChat() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let notes = dir.appendingPathComponent("notes")
        try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)

        let rs = ReportStore(dir: dir.appendingPathComponent("reports"))
        var existing = InspectionReport(createdAt: Date(timeIntervalSince1970: 1000), summary: "真实报告", grade: "A", learningComment: "好")
        existing.chatHistory = [ChatMessage(role: "user", content: "重要讨论")]
        try rs.save(existing)

        let store = Store(fileURL: dir.appendingPathComponent("data.json"))
        let llm = StubLLM(reply: "{}")
        let coordinator = try makeCoordinator(
            dir: dir,
            store: store,
            reportStore: rs,
            repoPath: notes.path,
            lastInspectionAt: Date().addingTimeInterval(60),
            llm: llm
        )
        #expect(coordinator.latestReport?.id == existing.id)

        await coordinator.runInspectionNow()
        #expect(llm.callCount == 0)
        #expect(coordinator.latestReport?.id == existing.id)
        #expect(coordinator.latestReport?.chatHistory?.count == 1)
        #expect(rs.all().count == 1)
        #expect(coordinator.state.lastInspectionAt != nil)
        #expect(coordinator.lastError == nil)
    }

    @Test func failedReportSaveDoesNotAdvanceCheckpointAndNextRunRecovers() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let notes = dir.appendingPathComponent("notes")
        try FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        let noteFile = notes.appendingPathComponent("today.md")
        try "新笔记内容".write(to: noteFile, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: noteFile.path)

        // 用一个普通文件占住 reports 路径，制造报告目录创建失败
        let blockedReports = dir.appendingPathComponent("blocked-reports")
        try Data("file not dir".utf8).write(to: blockedReports)
        let badRS = ReportStore(dir: blockedReports)
        let goodRS = ReportStore(dir: dir.appendingPathComponent("reports"))
        let previousTime = Date().addingTimeInterval(-3600)

        let store = Store(fileURL: dir.appendingPathComponent("data.json"))
        let llm = StubLLM(reply: "{\"summary\":\"正常报告\",\"learning_volume\":{\"grade\":\"B\",\"comment\":\"ok\"},\"findings\":[],\"goal_updates\":[],\"roadmap_updates\":[]}")
        let coordinator = try makeCoordinator(
            dir: dir,
            store: store,
            reportStore: badRS,
            repoPath: notes.path,
            lastInspectionAt: previousTime,
            llm: llm
        )
        let seededLast = try #require(coordinator.state.lastInspectionAt)
        await coordinator.runInspectionNow()
        #expect(coordinator.lastError != nil)
        #expect(coordinator.state.lastInspectionAt == seededLast)
        #expect(StateStore.load(from: dir.appendingPathComponent("state.json")).lastInspectionAt == seededLast)
        #expect(coordinator.latestReport == nil)

        // 故障恢复后再次运行：成功保存报告后才推进检查点
        let recovered = try makeCoordinator(
            dir: dir,
            store: store,
            reportStore: goodRS,
            repoPath: notes.path,
            lastInspectionAt: previousTime,
            llm: llm
        )
        await recovered.runInspectionNow()
        #expect(recovered.lastError == nil)
        #expect(recovered.latestReport?.summary == "正常报告")
        #expect(goodRS.all().count == 1)
        let savedLast = try #require(StateStore.load(from: dir.appendingPathComponent("state.json")).lastInspectionAt)
        #expect(savedLast > previousTime)
    }
}
