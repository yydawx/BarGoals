import Foundation
import Testing
@testable import BarGoalsKit

struct SourceSafetyTests {
    @Test func resolverHandlesSSHRelativeAndQueryStrings() {
        #expect(SourceResolver.resolve("git@github.com:owner/repo.git") == .github(repo: "owner/repo"))
        #expect(SourceResolver.resolve("git@github.com:owner/repo") == .github(repo: "owner/repo"))
        #expect(SourceResolver.resolve("git@cnb.cool:org/repo.git") == .gitURL(url: "git@cnb.cool:org/repo.git"))
        if case .local = SourceResolver.resolve("./notes") {} else {
            Issue.record("./notes should resolve to local path")
        }
        #expect(SourceResolver.resolve("owner/repo?tab=1") == .unknown("owner/repo?tab=1"))
        #expect(SourceResolver.resolve("a/b") == .github(repo: "a/b"))
    }

    @Test func gitCLITimeoutTerminatesWithoutBusyWaiting() async throws {
        let start = Date()
        do {
            _ = try await GitCLI.run(["5"], timeout: 0.2, executable: "/bin/sleep")
            Issue.record("Expected sleep to time out")
        } catch {
            let elapsed = Date().timeIntervalSince(start)
            #expect(elapsed < 2.0, "timeout took too long: \(elapsed)")
        }

        // 并发执行多个快速进程不被串行睡眠拖慢
        let results = try await withThrowingTaskGroup(of: Int32.self) { group -> [Int32] in
            for _ in 0..<20 {
                group.addTask {
                    let r = try await GitCLI.run(["--version"], timeout: 10)
                    return r.status
                }
            }
            var out: [Int32] = []
            for try await status in group { out.append(status) }
            return out
        }
        #expect(results.count == 20)
        #expect(results.allSatisfy { $0 == 0 })
    }

    @Test func gitMirrorHandlesChinesePathsRenamesAndPinnedRef() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("bg-zh-\(UUID().uuidString)")
        let work = root.appendingPathComponent("work")
        let mirrors = root.appendingPathComponent("mirrors")
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: work.appendingPathComponent("笔记"), withIntermediateDirectories: true)

        func git(_ args: [String]) async throws {
            let r = try await GitCLI.run(["-C", work.path, "-c", "commit.gpgSign=false"] + args, timeout: 30)
            #expect(r.status == 0, "git \(args) failed: \(r.stderr)")
        }
        try await git(["init", "-q", "-b", "main"])
        try await git(["config", "user.email", "t@example.com"])
        try await git(["config", "user.name", "tester"])
        let zhRel = "笔记/周记.md"
        try "# 第一周\n初始内容\n".write(to: work.appendingPathComponent(zhRel), atomically: true, encoding: .utf8)
        try await git(["add", "."])
        try await git(["commit", "-q", "-m", "添加中文笔记"])

        let source = GitMirrorNotesSource(url: work.path, branch: "main", mirrorRoot: mirrors)
        let now = Date()
        let first = try await source.delta(since: nil, lookbackDays: 1, now: now)
        #expect(first.files.map(\.filename).contains(zhRel))
        #expect(InspectionContextBuilder.isTextPath(zhRel))
        #expect(InspectionContextBuilder.candidateExcerptPaths(files: first.files, limit: 5).contains(zhRel))

        // 提交新改动后，用旧 head 作 ref 仍读到旧内容（片段锚定快照）
        let oldHead = first.head
        try "# 第一周\n第二版内容\n".write(to: work.appendingPathComponent(zhRel), atomically: true, encoding: .utf8)
        try await git(["add", "."])
        try await git(["commit", "-q", "-m", "更新周记"])
        let second = try await source.delta(since: now.addingTimeInterval(-3600), lookbackDays: 1, now: now)
        #expect(second.head != oldHead)
        let pinned = try await source.fileText(path: zhRel, ref: oldHead)
        #expect(pinned.contains("初始内容"))
        let latest = try await source.fileText(path: zhRel, ref: second.head)
        #expect(latest.contains("第二版内容"))

        // 重命名文件也不产出伪路径
        try await git(["mv", zhRel, "笔记/新名字.md"])
        try await git(["commit", "-q", "-m", "重命名中文文件"])
        let third = try await source.delta(since: now.addingTimeInterval(-3600), lookbackDays: 1, now: now)
        for f in third.files {
            #expect(!f.filename.contains("=>"))
            #expect(!f.filename.contains("\""))
        }
    }

    private final class CountingLLM: LLMCompleting, @unchecked Sendable {
        var count = 0
        func complete(system: String, user: String, jsonMode: Bool) async throws -> String {
            count += 1
            return "{\"summary\":\"s\"}"
        }
    }

    @Test func notesPathFilterSkipsLLMWhenOnlyOutsideFilesChanged() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("bg-notespath-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root.appendingPathComponent("src"), withIntermediateDirectories: true)
        try "int main() {}".write(to: root.appendingPathComponent("src/a.cpp"), atomically: true, encoding: .utf8)

        var config = AppConfig()
        config.repo = root.path
        config.llmAPIKey = "sk-test"
        config.notesPath = "notes"
        let llm = CountingLLM()
        let outcome = try await InspectorEngine(config: config, promptOverrideURL: nil).inspect(
            goals: [],
            roadmap: nil,
            state: RuntimeState(),
            llm: llm
        )
        #expect(outcome.skippedNoChanges)
        #expect(outcome.report == nil)
        #expect(llm.count == 0)
    }

    @Test func promptOverrideKeepsJSONFormatSuffix() {
        let s = PromptBuilder.systemPrompt(override: "请用自由段落点评")
        #expect(s.contains("自由段落点评"))
        #expect(s.contains("只输出一个 JSON 对象"))
        #expect(PromptBuilder.systemPrompt(override: nil) == PromptBuilder.defaultSystemPrompt)
    }
}
