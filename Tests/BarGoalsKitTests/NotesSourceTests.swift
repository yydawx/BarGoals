import Foundation
import Testing
@testable import BarGoalsKit

struct SourceResolverTests {
    @Test func resolvesTargets() {
        #expect(SourceResolver.resolve("https://github.com/a/b") == .github(repo: "a/b"))
        #expect(SourceResolver.resolve("https://github.com/a/b.git") == .github(repo: "a/b"))
        #expect(SourceResolver.resolve("https://www.github.com/a/b/tree/main") == .github(repo: "a/b"))
        #expect(SourceResolver.resolve("a/b") == .github(repo: "a/b"))
        #expect(SourceResolver.resolve("https://cnb.cool/org/repo") == .gitURL(url: "https://cnb.cool/org/repo"))
        #expect(SourceResolver.resolve("https://cnb.cool/org/repo.git") == .gitURL(url: "https://cnb.cool/org/repo.git"))
        if case .local(let url) = SourceResolver.resolve("/tmp/notes-demo") {
            #expect(url.path == "/tmp/notes-demo")
        } else {
            Issue.record("expected local path")
        }
        if case .local(let url) = SourceResolver.resolve("~/notes") {
            #expect(url.path.hasSuffix("/notes"))
        } else {
            Issue.record("expected local tilde path")
        }
        if case .local = SourceResolver.resolve("file:///tmp/notes-x") {
            // ok
        } else {
            Issue.record("expected file url local")
        }
        #expect(SourceResolver.resolve("") == .unknown(""))
        #expect(SourceResolver.resolve("something weird here") == .unknown("something weird here"))
    }
}

struct LocalNotesSourceTests {
    @Test func scansChangedTextFilesByMtime() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("bg-local-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: dir) }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let now = Date()
        let aURL = dir.appendingPathComponent("a.md")
        try "line1\nline2".write(to: aURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-60)], ofItemAtPath: aURL.path)

        let bURL = dir.appendingPathComponent("b.md")
        try "old".write(to: bURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-30 * 86400)], ofItemAtPath: bURL.path)

        try Data([0, 1, 2]).write(to: dir.appendingPathComponent("c.png"))

        try fm.createDirectory(at: dir.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try "hidden".write(to: dir.appendingPathComponent(".git/x.md"), atomically: true, encoding: .utf8)
        try fm.createDirectory(at: dir.appendingPathComponent("node_modules/pkg"), withIntermediateDirectories: true)
        try "x".write(to: dir.appendingPathComponent("node_modules/pkg/readme.md"), atomically: true, encoding: .utf8)

        let source = LocalNotesSource(root: dir)
        // 首次巡检：回看 lookbackDays 天
        let delta = try await source.delta(since: nil, lookbackDays: 1, now: now)
        #expect(!delta.firstRun)
        #expect(delta.commits.isEmpty)
        #expect(delta.files.map(\.filename) == ["a.md"])
        #expect(delta.files[0].additions == 2)
        #expect(delta.note != nil)
        #expect(delta.head.contains("T"))
        let text = try await source.fileText(path: "a.md")
        #expect(text.contains("line1"))

        // 上次巡检在 30 秒前：a.md（60 秒前修改）不算新增
        let unchanged = try await source.delta(since: now.addingTimeInterval(-30), lookbackDays: 1, now: now.addingTimeInterval(60))
        #expect(unchanged.isEmpty)

        // 新文件在上次巡检之后修改 → 增量只包含它
        let newURL = dir.appendingPathComponent("new.md")
        try "fresh".write(to: newURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(120)], ofItemAtPath: newURL.path)
        let changed = try await source.delta(since: now.addingTimeInterval(-30), lookbackDays: 1, now: now.addingTimeInterval(180))
        #expect(changed.files.map(\.filename) == ["new.md"])
    }
}

struct GitMirrorNotesSourceTests {
    @Test func incrementalDeltaOnLocalRepo() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("bg-mirror-\(UUID().uuidString)")
        let work = root.appendingPathComponent("work")
        let mirrors = root.appendingPathComponent("mirrors")
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: work, withIntermediateDirectories: true)

        func git(_ args: [String]) async throws {
            let result = try await GitCLI.run(["-C", work.path, "-c", "commit.gpgSign=false"] + args, timeout: 30)
            #expect(result.status == 0, "git \(args) failed: \(result.stderr)")
        }
        try await git(["init", "-q", "-b", "main"])
        try await git(["config", "user.email", "t@example.com"])
        try await git(["config", "user.name", "tester"])
        try "# note 1\n".write(to: work.appendingPathComponent("note.md"), atomically: true, encoding: .utf8)
        try await git(["add", "."])
        try await git(["commit", "-q", "-m", "Add first note"])

        let source = GitMirrorNotesSource(url: work.path, branch: "main", mirrorRoot: mirrors)
        let now = Date()
        let first = try await source.delta(since: nil, lookbackDays: 1, now: now)
        #expect(!first.firstRun)
        #expect(first.commits.count == 1)
        #expect(first.commits[0].message == "Add first note")
        #expect(first.files.contains { $0.filename == "note.md" })
        #expect(first.head.count == 40)
        let text = try await source.fileText(path: "note.md")
        #expect(text.contains("note 1"))

        // since 在提交之后：没有新的 commit
        let none = try await source.delta(since: now.addingTimeInterval(3600), lookbackDays: 1, now: now)
        #expect(none.isEmpty)

        try "line1\nline2\nline3\n".write(to: work.appendingPathComponent("note.md"), atomically: true, encoding: .utf8)
        try "new".write(to: work.appendingPathComponent("plan.md"), atomically: true, encoding: .utf8)
        try await git(["add", "."])
        try await git(["commit", "-q", "-m", "Update notes"])

        // 增量：since 在两次提交之前 → 两个提交都在范围内
        let second = try await source.delta(since: now.addingTimeInterval(-3600), lookbackDays: 1, now: now)
        #expect(second.commits.count == 2)
        #expect(second.commits.first?.message == "Update notes")
        #expect(second.files.map(\.filename).sorted() == ["note.md", "plan.md"])
        #expect(second.head != first.head)
    }
}

private struct FakeSource: NotesSource {
    var head = "head1"
    var text = "本周学习了 QEMU 启动流程"
    func delta(since: Date?, lookbackDays: Int, now: Date) async throws -> SourceDelta {
        if since != nil {
            return SourceDelta(head: head, commits: [], files: [], firstRun: false)
        }
        return SourceDelta(
            head: head,
            commits: [GitHubCommit(sha: "c1", message: "docs: week 1", date: Date(timeIntervalSince1970: 1_800_000_000))],
            files: [GitHubFileChange(filename: "notes/week1.md", additions: 10, deletions: 1)],
            firstRun: true
        )
    }
    func fileText(path: String) async throws -> String { text }
}

private final class MockLLM: LLMCompleting, @unchecked Sendable {
    var reply: String
    var lastUser = ""
    init(reply: String) { self.reply = reply }
    func complete(system: String, user: String, jsonMode: Bool) async throws -> String {
        lastUser = user
        return reply
    }
}

struct InspectorEngineTests {
    @Test func runsWithInjectedSourceAndLLM() async throws {
        var config = AppConfig()
        config.repo = "/tmp/whatever"
        config.llmAPIKey = "sk-test"
        let llm = MockLLM(reply: """
        {"summary":"稳步推进","learning_volume":{"grade":"A","comment":"不错"},"findings":["继续保持"],"goal_updates":[{"goal":"完成 K230 PR","suggested_progress":0.7,"reason":"有相关笔记"}],"roadmap_updates":[]}
        """)
        let goal = Goal(title: "完成 K230 PR", deadline: nil, progress: 0.5)
        let engine = InspectorEngine(config: config, promptOverrideURL: nil, source: FakeSource())
        let outcome = try await engine.inspect(
            goals: [goal],
            roadmap: nil,
            state: RuntimeState(),
            now: Date(timeIntervalSince1970: 1_800_000_100),
            llm: llm
        )
        #expect(!outcome.skippedNoChanges)
        let report = try #require(outcome.report)
        #expect(report.summary == "稳步推进")
        #expect(report.grade == "A")
        #expect(report.metrics.commits == 1)
        #expect(report.metrics.filesChanged == 1)
        #expect(report.goalSuggestions.count == 1)
        #expect(report.goalSuggestions.first?.goalID == goal.id)
        #expect(outcome.newState.lastCheckedSHA == "head1")
        #expect(llm.lastUser.contains("本周学习了 QEMU 启动流程"))

        // 第二次：since 非 nil 且 delta 为空 → 跳过评测且不产出占位报告
        let skipped = try await engine.inspect(
            goals: [goal],
            roadmap: nil,
            state: outcome.newState,
            now: Date(timeIntervalSince1970: 1_800_100_000),
            llm: llm
        )
        #expect(skipped.skippedNoChanges)
        #expect(skipped.report == nil)
        #expect(skipped.newState.lastCheckedSHA == "head1")

        // dry-run：不调 LLM、不移动 checkpoint
        let llm2 = MockLLM(reply: "{}")
        let doneTodo = Todo(
            title: "完成先导作业",
            isDone: true,
            createdAt: Date(timeIntervalSince1970: 1_800_000_000),
            completedAt: Date(timeIntervalSince1970: 1_800_000_500)
        )
        let dry = try await InspectorEngine(config: config, promptOverrideURL: nil, source: FakeSource()).inspect(
            goals: [goal],
            roadmap: nil,
            todos: [doneTodo],
            profile: "研一学生，每天可投入两小时",
            state: RuntimeState(),
            now: Date(timeIntervalSince1970: 1_800_000_100),
            llm: llm2,
            dryRun: true
        )
        #expect(dry.report == nil)
        #expect(dry.userPrompt.contains("完成 K230 PR"))
        #expect(dry.userPrompt.contains("完成先导作业"))
        #expect(dry.userPrompt.contains("研一学生，每天可投入两小时"))
        #expect(llm2.lastUser.isEmpty)
    }
}
