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
        case "ask": await runAsk(rest)
        case "gen-notes": await runGenNotes(rest)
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
          bargoals-harness ask <消息>                    单轮询问 AI 助手（不写入对话记录）
          bargoals-harness gen-notes [--force]           给路线图条目批量生成验收标准备注（跳过已有）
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
            let profile = (try? String(contentsOf: AppPaths.profileFile, encoding: .utf8)) ?? ""
            let outcome = try await engine.inspect(
                goals: store.sortedGoals(),
                roadmap: store.roadmap,
                todos: store.todos,
                profile: profile,
                state: state,
                dryRun: dryRun
            )
            if dryRun {
                if outcome.skippedNoChanges { print("（自上次巡检以来没有新的笔记变更）") }
                print("=== SYSTEM ===\n\(outcome.systemPrompt)\n\n=== USER ===\n\(outcome.userPrompt)")
                return
            }
            if outcome.skippedNoChanges {
                _ = try StateStore.update { s in
                    s.lastInspectionAt = outcome.newState.lastInspectionAt
                    s.lastInspectionAttemptAt = nil
                    s.inspectionFailureCount = nil
                }
                print("无新笔记变更，已跳过 LLM 评测（保留上一份报告）")
                return
            }
            if let report = outcome.report {
                let reportStore = ReportStore()
                try reportStore.save(report)
                _ = try StateStore.update { s in
                    s.lastCheckedSHA = outcome.newState.lastCheckedSHA
                    s.lastInspectionAt = outcome.newState.lastInspectionAt
                    s.lastInspectionAttemptAt = nil
                    s.inspectionFailureCount = nil
                }
                reportStore.prune()
                print("""
                巡检完成 ✓
                总结：\(report.summary)
                学习量：\(report.grade) — \(report.learningComment)
                统计：提交 \(report.metrics.commits) · 活跃 \(report.metrics.activeDays) 天 · +\(report.metrics.additions) −\(report.metrics.deletions) 行 · 文件 \(report.metrics.filesChanged)
                建议：目标 \(report.goalSuggestions.count) 条，路线图 \(report.roadmapSuggestions.count) 条
                """)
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
            if apply {
                // LLM 等待期间数据可能已变化：在锁内基于磁盘最新状态重新合并，避免旧快照覆盖与重复新增
                var appliedLines: [String] = []
                Store.updateOnDisk { latestStore in
                    let freshPlan = ImportMerger.makePlan(spec: spec, goals: latestStore.sortedGoals(), roadmap: latestStore.roadmap)
                    appliedLines = latestStore.applyImportPlan(freshPlan)
                }
                print("应用结果：")
                for line in appliedLines { print("  · \(line)") }
            } else {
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
            history: withUser.chatHistory ?? [],
            recentReports: ReportStore().recent(limit: 10)
        )
        do {
            let raw = try await DeepSeekClient(config: config).complete(
                system: ChatPromptBuilder.system,
                user: prompt,
                jsonMode: true
            )
            let parsed = try AssistantParser.parse(raw)
            let appendedUser = ChatMessage(role: "user", content: text)
            let appendedAssistant = ChatMessage(
                role: "assistant",
                content: parsed.reply,
                actions: parsed.actions.isEmpty ? nil : parsed.actions
            )
            try ReportStore().update(id: report.id) { r in
                r.chatHistory = (r.chatHistory ?? []) + [appendedUser, appendedAssistant]
            }
            print(parsed.reply)
            for action in parsed.actions {
                print("  · action \(action.kind): \(action.summaryText)")
            }
        } catch {
            print("失败：\(error.localizedDescription)")
            exit(1)
        }
    }

    @MainActor
    static func runAsk(_ args: [String]) async {
        var args = args
        var imageData: Data?
        var imageMime = "image/png"
        if let idx = args.firstIndex(of: "--image"), idx + 1 < args.count {
            let path = (args[idx + 1] as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: path)
            imageData = try? Data(contentsOf: url)
            switch url.pathExtension.lowercased() {
            case "jpg", "jpeg": imageMime = "image/jpeg"
            case "gif": imageMime = "image/gif"
            default: imageMime = "image/png"
            }
            args.removeSubrange(idx...(idx + 1))
        }
        let text = args.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || imageData != nil else {
            print("用法: bargoals-harness ask [--image 图片路径] <消息>")
            return
        }
        let config = ConfigStore.load()
        guard !config.llmAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            print("未配置：请先填写 DeepSeek API Key")
            exit(1)
        }
        let store = Store()
        let history = [AssistantMessage(role: "user", content: text)]
        let profile = (try? String(contentsOf: AppPaths.profileFile, encoding: .utf8)) ?? ""
        let prompt = AssistantPromptBuilder.user(
            goals: store.sortedGoals(),
            roadmap: store.roadmap,
            todos: store.todoGroups().active,
            profile: profile,
            reports: ReportStore().recent(limit: 10),
            history: history
        )
        do {
            let raw = try await DeepSeekClient(config: config).complete(
                system: AssistantPromptBuilder.system,
                user: prompt,
                imageData: imageData,
                imageMime: imageMime,
                jsonMode: true
            )
            let parsed = try AssistantParser.parse(raw, goals: store.sortedGoals(), roadmap: store.roadmap)
            print("回复：\(parsed.reply)")
            if let p = parsed.profile, !p.isEmpty { print("（模型给出了档案更新，\(p.count) 字）") }
            for action in parsed.actions {
                print("  · action \(action.kind): goal=\(action.goal ?? "-") progress=\(action.progress.map { String($0) } ?? "-") deadline=\(action.deadline ?? "-") stage=\(action.stage ?? "-") item=\(action.item ?? "-") note=\(action.note ?? "-") done=\(action.done.map { String($0) } ?? "-") title=\(action.title ?? "-")")
            }
        } catch {
            print("失败：\(error.localizedDescription)")
            exit(1)
        }
    }

    @MainActor
    static func runGenNotes(_ args: [String]) async {
        let force = args.contains("--force")
        let config = ConfigStore.load()
        guard !config.llmAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            print("未配置：请先填写 DeepSeek API Key")
            exit(1)
        }
        let store = Store()
        guard let roadmap = store.roadmap else {
            print("没有路线图")
            exit(1)
        }
        let client = DeepSeekClient(config: config)
        let system = "你是学习路线设计助手。为给定阶段中的每条学习条目生成简洁、可检验的「验收标准」。只输出 JSON。"
        var updated = 0
        var failed = 0
        for stage in roadmap.stages {
            let targets = stage.items.filter {
                force || ($0.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            guard !targets.isEmpty else { continue }
            let titles = targets.map(\.title)
            var user = "## 阶段：\(stage.title)\n\n为下面每条学习条目生成验收标准。要求：每条 1 句话、不超过 60 字；写成可检验的结果（如「能独立…」「产出一份…」「完成…并验证…」）；紧扣条目本身；不要编号；不要重复条目原文。\n\n"
            for t in titles { user += "- \(t)\n" }
            user += "\n## 输出 JSON 格式（只输出该 JSON）\n{\"notes\":{\"<条目标题，与上面完全一致>\":\"<验收标准>\"}}"
            do {
                let raw = try await client.complete(system: system, user: user, jsonMode: true)
                let cleaned = ReportParser.stripFences(raw)
                guard let data = cleaned.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: data),
                      let root = obj as? [String: Any] else {
                    failed += targets.count
                    print("阶段「\(stage.title)」返回无法解析，跳过 \(targets.count) 条")
                    continue
                }
                var map: [String: String] = [:]
                if let notes = root["notes"] as? [String: Any] {
                    for (k, v) in notes { if let str = v as? String { map[k] = str } }
                } else {
                    for (k, v) in root { if let str = v as? String { map[k] = str } }
                }
                if map.isEmpty, let arr = (root["notes"] as? [Any]) ?? (root["items"] as? [Any]) {
                    for case let dict as [String: Any] in arr {
                        if let t = (dict["title"] as? String) ?? (dict["item"] as? String),
                           let n = (dict["note"] as? String) ?? (dict["acceptance"] as? String) {
                            map[t] = n
                        }
                    }
                }
                let keys = Array(map.keys)
                var resolvedNotes: [UUID: String] = [:]
                for item in targets {
                    var note = map[item.title]
                    if note == nil, let idx = TitleMatch.index(of: item.title, in: keys) {
                        note = map[keys[idx]]
                    }
                    if let n = note?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty {
                        resolvedNotes[item.id] = n
                    }
                }
                // 每阶段基于磁盘最新状态合并一次写盘，不覆盖等待期间 GUI 里手动写好的备注
                var ok = 0
                Store.updateOnDisk { latestStore in
                    let currentItems = (latestStore.roadmap?.stages ?? []).flatMap(\.items)
                    for item in targets {
                        guard let current = currentItems.first(where: { $0.id == item.id }),
                              let note = resolvedNotes[item.id] else { continue }
                        let existing = (current.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        guard force || existing.isEmpty else { continue }
                        latestStore.setRoadmapItemNote(id: item.id, note: note)
                        ok += 1
                    }
                }
                updated += ok
                failed += targets.count - ok
                print("阶段「\(stage.title)」: \(ok)/\(targets.count) 条已写入")
            } catch {
                failed += targets.count
                print("阶段「\(stage.title)」失败：\(error.localizedDescription)")
            }
        }
        print("完成：写入 \(updated) 条，失败/缺失 \(failed) 条")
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
            let delta = try await source.delta(since: nil, lookbackDays: max(1, config.lookbackDays), now: Date())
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
