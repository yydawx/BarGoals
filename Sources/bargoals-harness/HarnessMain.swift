import Foundation
import BarGoalsKit

@main
struct HarnessMain {
    @MainActor
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        guard let cmd = args.first else {
            printUsage()
            return
        }
        let rest = Array(args.dropFirst())
        switch cmd {
        case "inspect": await runInspect(rest)
        case "import": await runImport(rest)
        case "chat": await runChat(rest)
        case "show-report": showReport()
        case "doctor": await doctor()
        default: printUsage()
        }
    }

    static func printUsage() {
        print("""
        bargoals-harness — BarGoals 巡检/导入调试工具

        用法:
          bargoals-harness inspect [--dry-run]           执行一次巡检（--dry-run 只打印发给 LLM 的 prompt）
          bargoals-harness import [--dry-run] [--apply] <文本文件>
                                                         从文字文件（不传则读 stdin）抽取目标/路线图，默认只预览
          bargoals-harness chat <消息>                   基于最近一份巡检报告继续对话
          bargoals-harness show-report                   打印最近一份巡检报告 JSON
          bargoals-harness doctor                        检查配置与连通性
        """)
    }

    @MainActor
    static func runInspect(_ args: [String]) async {
        let dryRun = args.contains("--dry-run")
        let config = ConfigStore.load()
        guard config.isInspectionConfigured else {
            print("未配置：请先在 BarGoals 设置里填写 GitHub 仓库和 DeepSeek API Key（配置文件：\(AppPaths.configFile.path)）")
            exit(1)
        }
        let store = Store()
        let state = StateStore.load()
        let engine = InspectorEngine(config: config)
        do {
            let outcome = try await engine.inspect(
                goals: store.sortedGoals(),
                roadmap: store.roadmap,
                state: state,
                dryRun: dryRun
            )
            if dryRun {
                if outcome.skippedNoChanges { print("（自上次巡检以来没有新提交）") }
                print("=== SYSTEM ===\n\(outcome.systemPrompt)\n\n=== USER ===\n\(outcome.userPrompt)")
                return
            }
            StateStore.save(outcome.newState)
            if let report = outcome.report {
                let reportStore = ReportStore()
                try? reportStore.save(report)
                reportStore.prune()
                print("""
                巡检完成 ✓
                总结：\(report.summary)
                学习量：\(report.grade) — \(report.learningComment)
                统计：提交 \(report.metrics.commits) · 活跃 \(report.metrics.activeDays) 天 · +\(report.metrics.additions) −\(report.metrics.deletions) 行 · 文件 \(report.metrics.filesChanged)
                建议：目标 \(report.goalSuggestions.count) 条，路线图 \(report.roadmapSuggestions.count) 条
                """)
            } else if outcome.skippedNoChanges {
                print("无新提交，已跳过 LLM 评测")
            }
        } catch {
            print("失败：\(error.localizedDescription)")
            exit(1)
        }
    }

    @MainActor
    static func runImport(_ args: [String]) async {
        let dryRun = args.contains("--dry-run")
        let apply = args.contains("--apply")
        let config = ConfigStore.load()
        guard !config.llmAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            print("未配置：请先填写 DeepSeek API Key")
            exit(1)
        }

        var rawText: String?
        if let path = args.first(where: { !$0.hasPrefix("--") }) {
            rawText = try? String(contentsOfFile: path, encoding: .utf8)
            if rawText == nil {
                print("无法读取文件：\(path)")
                exit(1)
            }
        }
        if rawText == nil {
            let data = FileHandle.standardInput.readDataToEndOfFile()
            rawText = String(data: data, encoding: .utf8)
        }
        let text = (rawText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            print("没有输入文字：用法 bargoals-harness import [--dry-run] [--apply] <文本文件>（不传文件则通过 stdin 传入）")
            exit(1)
        }

        let store = Store()
        let prompt = ImportPromptBuilder.user(
            fileText: String(text.prefix(24000)),
            existingGoals: store.sortedGoals(),
            roadmap: store.roadmap
        )
        if dryRun {
            print("=== SYSTEM ===\n\(ImportPromptBuilder.system)\n\n=== USER ===\n\(prompt)")
            return
        }
        do {
            let raw = try await DeepSeekClient(config: config).complete(system: ImportPromptBuilder.system, user: prompt, jsonMode: true)
            let spec = try ImportParser.parse(raw)
            let plan = ImportMerger.makePlan(spec: spec, goals: store.sortedGoals(), roadmap: store.roadmap)
            print("导入预览：")
            for line in plan.summaryLines { print("  · \(line)") }
            if apply && plan.hasChanges {
                store.applyImportPlan(plan)
                print("已应用 ✓")
            } else if !apply {
                print("（预览模式；加 --apply 写入）")
            }
        } catch {
            print("失败：\(error.localizedDescription)")
            exit(1)
        }
    }

    @MainActor
    static func runChat(_ args: [String]) async {
        let text = args.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            print("用法: bargoals-harness chat <消息>")
            return
        }
        let config = ConfigStore.load()
        guard !config.llmAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            print("未配置：请先填写 DeepSeek API Key")
            exit(1)
        }
        guard let report = ReportStore().latest() else {
            print("没有巡检报告，先跑一次 inspect")
            exit(1)
        }
        let store = Store()
        var withUser = report
        withUser.chatHistory = (report.chatHistory ?? []) + [ChatMessage(role: "user", content: text)]
        let prompt = ChatPromptBuilder.user(
            report: withUser,
            goals: store.sortedGoals(),
            roadmap: store.roadmap,
            history: withUser.chatHistory ?? []
        )
        do {
            let reply = try await DeepSeekClient(config: config).complete(
                system: ChatPromptBuilder.system,
                user: prompt,
                jsonMode: false
            )
            var after = withUser
            after.chatHistory = (after.chatHistory ?? []) + [
                ChatMessage(role: "assistant", content: reply.trimmingCharacters(in: .whitespacesAndNewlines)),
            ]
            try? ReportStore().save(after)
            print(reply.trimmingCharacters(in: .whitespacesAndNewlines))
        } catch {
            print("失败：\(error.localizedDescription)")
            exit(1)
        }
    }

    static func showReport() {
        guard let report = ReportStore().latest() else {
            print("没有巡检报告")
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(report), let text = String(data: data, encoding: .utf8) {
            print(text)
        }
    }

    @MainActor
    static func doctor() async {
        let config = ConfigStore.load()
        print("配置文件：\(AppPaths.configFile.path)")
        print("巡检资料位置：\(config.repo.isEmpty ? "（未配置）" : config.repo) 分支：\(config.branch)")
        print("LLM：\(config.llmBaseURL) / \(config.llmModel)，API Key：\(config.llmAPIKey.isEmpty ? "未配置" : "已配置")")
        do {
            let source = try NotesSourceFactory.make(config: config)
            let delta = try await source.delta(previous: nil, lookbackDays: max(1, config.lookbackDays), now: Date())
            print("资料源 ✓ 回看期内 \(delta.commits.count) 个提交 / \(delta.files.count) 个变更文件")
        } catch {
            print("资料源 ✗ \(error.localizedDescription)")
        }
        do {
            let reply = try await DeepSeekClient(config: config).complete(system: "", user: "请只回复 pong", jsonMode: false)
            print("DeepSeek ✓ \(reply.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30))")
        } catch {
            print("DeepSeek ✗ \(error.localizedDescription)")
        }
    }
}
