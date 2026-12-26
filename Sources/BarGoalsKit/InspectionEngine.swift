import Foundation

// MARK: - Title matching

public enum TitleMatch {
    public static func normalize(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "")
    }

    /// 仅做规范化后的精确匹配；同名多条视为歧义返回 nil。
    public static func exactIndex(of query: String, in titles: [String]) -> Int? {
        let q = normalize(query)
        guard !q.isEmpty else { return nil }
        let exact = titles.indices.filter { normalize(titles[$0]) == q }
        return exact.count == 1 ? exact[0] : nil
    }

    /// 先精确匹配（规范化后），再退化到唯一的包含匹配；有歧义返回 nil。
    public static func index(of query: String, in titles: [String]) -> Int? {
        let q = normalize(query)
        guard !q.isEmpty else { return nil }
        let exact = titles.indices.filter { normalize(titles[$0]) == q }
        if exact.count == 1 { return exact[0] }
        if exact.count > 1 { return nil }
        let fuzzy = titles.indices.filter { i in
            let t = normalize(titles[i])
            guard !t.isEmpty else { return false }
            return t.contains(q) || q.contains(t)
        }
        return fuzzy.count == 1 ? fuzzy[0] : nil
    }
}

// MARK: - Errors

public enum InspectorError: LocalizedError {
    case notConfigured(String)
    case invalidJSON(String)
    case schemaMismatch(String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured(let m): return m
        case .invalidJSON(let body): return "模型返回的不是有效 JSON：\(body)"
        case .schemaMismatch(let detail): return "模型返回的 JSON 字段结构不符：\(detail)"
        }
    }
}

// MARK: - Context building

public struct FileExcerpt: Equatable {
    public var path: String
    public var text: String

    public init(path: String, text: String) {
        self.path = path
        self.text = text
    }
}

public enum InspectionContextBuilder {
    public static let textExtensions: Set<String> = [
        "md", "markdown", "txt", "org", "rst", "tex", "json", "yaml", "yml", "csv",
        "swift", "c", "h", "cpp", "py", "js", "ts", "rs", "go", "sh", "toml", "html", "css",
    ]

    public static func isTextPath(_ path: String) -> Bool {
        textExtensions.contains((path as NSString).pathExtension.lowercased())
    }

    public static func metrics(
        commits: [GitHubCommit],
        files: [GitHubFileChange],
        firstRun: Bool,
        now: Date,
        calendar: Calendar
    ) -> InspectionMetrics {
        let days = Set(commits.compactMap { $0.date.map { calendar.startOfDay(for: $0) } })
        let additions = files.reduce(0) { $0 + $1.additions }
        let deletions = files.reduce(0) { $0 + $1.deletions }
        var groups: [String: Int] = [:]
        for f in files {
            let parts = f.filename.split(separator: "/")
            let key = parts.isEmpty ? f.filename : parts.prefix(2).joined(separator: "/")
            groups[key, default: 0] += 1
        }
        let top = groups
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(5)
            .map { "\($0.key)（\($0.value) 个文件）" }
        let dates = commits.compactMap { $0.date }
        return InspectionMetrics(
            commits: commits.count,
            activeDays: days.count,
            additions: additions,
            deletions: deletions,
            filesChanged: files.count,
            topPaths: Array(top),
            windowStart: dates.min(),
            windowEnd: now,
            firstRun: firstRun
        )
    }

    public static func candidateExcerptPaths(files: [GitHubFileChange], limit: Int) -> [String] {
        files.filter { isTextPath($0.filename) }
            .sorted { ($0.additions + $0.deletions) > ($1.additions + $1.deletions) }
            .prefix(max(0, limit))
            .map(\.filename)
    }

    public static func excerpt(text: String, maxLines: Int, maxLineChars: Int = 160, maxTotalChars: Int = 1600) -> String {
        var lines: [String] = []
        for raw in text.lazy.split(separator: "\n", omittingEmptySubsequences: false).prefix(maxLines) {
            lines.append(String(raw.prefix(maxLineChars)))
        }
        let joined = lines.joined(separator: "\n")
        return String(joined.prefix(maxTotalChars))
    }
}

// MARK: - Prompts

public enum PromptBuilder {
    public static let defaultSystemPrompt = """
    你是一个严谨的学习与项目进展分析师。根据用户档案、目标、学习路线完成情况、全部个人待办完成情况，以及客观数据和笔记摘要，评估其近期学习量，并综合评估现有目标的完成进度建议。你只输出一个 JSON 对象，不要输出任何其他文字或代码块标记。
    """

    public static func systemPrompt(override: String?) -> String {
        let suffix = "\n\n必须只输出一个 JSON 对象，严格遵循用户消息中的字段结构，不要输出 Markdown 代码块标记或其他文字。"
        if let override, !override.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return override + suffix
        }
        return defaultSystemPrompt
    }

    private static func makeDateFormatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = format
        return f
    }

    public static func inspectionUser(
        now: Date,
        goals: [Goal],
        roadmap: Roadmap?,
        todos: [Todo] = [],
        profile: String = "",
        metrics: InspectionMetrics,
        commits: [GitHubCommit],
        files: [GitHubFileChange],
        excerpts: [FileExcerpt],
        lookbackDays: Int,
        since: Date? = nil,
        note: String? = nil
    ) -> String {
        let df = makeDateFormatter("yyyy-MM-dd HH:mm")
        let dayFormatter = makeDateFormatter("yyyy-MM-dd")
        var out = ""
        out += "## 当前时间\n\(df.string(from: now))\n\n"

        out += "## 现有目标（标题 | 截止日期 | 当前进度）\n"
        if goals.isEmpty {
            out += "（无）\n"
        } else {
            for g in goals {
                let dl = g.deadline.map { dayFormatter.string(from: $0) } ?? "无"
                out += "- \(g.title) | \(dl) | \(Int((g.progress * 100).rounded()))%\n"
            }
        }
        out += "\n"

        out += "## 用户档案（与目标相关的长期个人信息）\n"
        let trimmedProfile = profile.trimmingCharacters(in: .whitespacesAndNewlines)
        out += trimmedProfile.isEmpty ? "（空）\n" : trimmedProfile + "\n"
        out += "\n"

        if let roadmap, !roadmap.stages.isEmpty {
            out += "## 学习路线：\(roadmap.title)\n"
            for stage in roadmap.stages {
                out += "- 阶段「\(stage.title)」（已完成 \(stage.doneCount)/\(stage.items.count)）\n"
                for item in stage.items {
                    out += "  - [\(item.isDone ? "x" : " ")] \(item.title)\n"
                    if let note = item.note, !note.isEmpty {
                        out += "      （备注：\(note.replacingOccurrences(of: "\n", with: " "))）\n"
                    }
                }
            }
            out += "\n"
        }

        out += todoSection(todos: todos, now: now, dayFormatter: dayFormatter)

        out += "## 本次巡检范围\n"
        if let since {
            out += "上次巡检（\(df.string(from: since))）之后编辑或提交过的笔记\n"
        } else {
            out += "首次巡检：回看最近 \(lookbackDays) 天\n"
        }
        out += "\n## 客观统计（由程序计算，可信）\n"
        out += "提交数 \(metrics.commits) · 活跃天数 \(metrics.activeDays) · 新增 \(metrics.additions) 行 · 删除 \(metrics.deletions) 行 · 变更文件 \(metrics.filesChanged) 个\n"
        if !metrics.topPaths.isEmpty {
            out += "主要改动位置：\(metrics.topPaths.joined(separator: "；"))\n"
        }
        if let note, !note.isEmpty {
            out += "说明：\(note)\n"
        }
        out += "\n"

        if !commits.isEmpty {
            out += "## 最近提交（最多 60 条）\n"
            for c in commits.prefix(60) {
                let d = c.date.map { dayFormatter.string(from: $0) } ?? "?"
                let msg = c.message.replacingOccurrences(of: "\n", with: " ").prefix(100)
                out += "- [\(d)] \(msg)\n"
            }
            out += "\n"
        }

        if !files.isEmpty {
            out += "## 变更文件（最多 60 个）\n"
            for f in files.prefix(60) {
                out += "- \(f.filename)（+\(f.additions) −\(f.deletions)）\n"
            }
            out += "\n"
        }

        if !excerpts.isEmpty {
            out += "## 笔记片段（节选）\n"
            for e in excerpts {
                out += "### \(e.path)\n\(e.text)\n\n"
            }
        }

        out += """
        ## 任务
        综合用户档案（背景、时间安排与约束）、现有目标、学习路线各阶段与条目的完成情况、全部个人待办的完成情况，以及本次的客观数据与笔记内容：
        1. 总结本期进展（summary，不超过 60 字）。
        2. 评价近期学习量（learning_volume.grade 用 A/B/C/D 等级，comment 不超过 100 字）。
        3. 给出 0-5 条观察或建议（findings）。
        4. 综合评估每个现有目标的完成进度：结合路线图完成比例、全部待办的完成情况、档案中的时间约束与近期笔记/提交证据，有依据时给出 goal_updates（goal 必须原样使用「现有目标」中的标题，suggested_progress 为 0-1 小数，reason 不超过 50 字并说明主要依据）；认为当前进度合理可省略。
        5. 若学习路线中有条目看起来已完成/未完成，可给出 roadmap_updates（stage/item 原样使用路线图中标题，suggested_done 为 true/false，reason 不超过 50 字）；没有就留空数组。

        ## 输出 JSON 格式（只输出该 JSON，严格使用下列字段名与类型，不要添加额外字段）
        {"summary":"...","learning_volume":{"grade":"B","comment":"..."},"findings":["..."],"goal_updates":[{"goal":"...","suggested_progress":0.6,"reason":"..."}],"roadmap_updates":[{"stage":"...","item":"...","suggested_done":true,"reason":"..."}]}
        注意：suggested_progress 必须是 0 到 1 的小数（不要写成百分比或字符串）；suggested_done 必须是 true/false。
        """
        return out
    }

    private static func todoSection(todos: [Todo], now: Date, dayFormatter: DateFormatter) -> String {
        var out = "## 个人待办完成情况（全部）\n"
        let done = todos.filter(\.isDone)
        let active = todos.filter { !$0.isDone }
        let weekAgo = now.addingTimeInterval(-7 * 24 * 3600)
        let recentDone = done.filter { ($0.completedAt ?? .distantPast) >= weekAgo }.count
        out += "共 \(todos.count) 项：已完成 \(done.count) 项，未完成 \(active.count) 项（最近 7 天完成 \(recentDone) 项）\n"
        if !active.isEmpty {
            out += "未完成（最多列 60 条）：\n"
            for todo in active.sorted(by: { $0.createdAt < $1.createdAt }).prefix(60) {
                out += "- [ ] \(todo.title)（创建于 \(dayFormatter.string(from: todo.createdAt))）\n"
            }
        }
        // 已完成明细只展开近 14 天（封顶 80 条），更早的用总数汇总，避免历史积累撑爆 prompt
        let detailCutoff = now.addingTimeInterval(-14 * 24 * 3600)
        let sortedDone = done.sorted(by: { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) })
        let detailDone = sortedDone.filter { ($0.completedAt ?? .distantPast) >= detailCutoff }.prefix(80)
        if !detailDone.isEmpty {
            out += "近期已完成（近 14 天明细）：\n"
            for todo in detailDone {
                let when = todo.completedAt.map { dayFormatter.string(from: $0) } ?? "未知"
                out += "- [x] \(todo.title)（完成于 \(when)）\n"
            }
        }
        let listedDoneCount = detailDone.count
        if done.count > listedDoneCount {
            out += "更早已完成：其余 \(done.count - listedDoneCount) 项（略去明细）\n"
        }
        out += "\n"
        return out
    }
}

// MARK: - Report parsing

public struct ParsedReport: Equatable {
    public var summary: String
    public var grade: String
    public var comment: String
    public var findings: [String]
    public var goalSuggestions: [GoalSuggestion]
    public var roadmapSuggestions: [RoadmapSuggestion]
}

public enum ReportParser {
    public static func stripFences(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // 本身已是合法 JSON 对象时直接返回：字符串值内部的 ``` 代码块绝不能触发外层围栏截断
        if let data = trimmed.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data),
           obj is [String: Any] {
            return trimmed
        }
        if trimmed.hasPrefix("```"), trimmed.hasSuffix("```") {
            var lines = trimmed.components(separatedBy: "\n")
            if lines.count >= 2 {
                lines.removeFirst()
                if lines.last?.trimmingCharacters(in: .whitespaces).hasPrefix("```") == true {
                    lines.removeLast()
                }
                let inner = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !inner.isEmpty { return inner }
            }
        }
        if let first = trimmed.firstIndex(of: "{"), let last = trimmed.lastIndex(of: "}") {
            return String(trimmed[first...last])
        }
        return trimmed
    }

    // MARK: lenient value helpers

    private static func stringValue(_ any: Any?) -> String? {
        switch any {
        case let s as String:
            return s
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            return n.stringValue
        default:
            return nil
        }
    }

    private static func doubleValue(_ any: Any?) -> Double? {
        let value: Double?
        switch any {
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            value = n.doubleValue
        case let s as String:
            let cleaned = s.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "%", with: "")
            value = Double(cleaned)
        default:
            value = nil
        }
        guard let value, value.isFinite else { return nil }
        return value
    }

    private static func boolValue(_ any: Any?) -> Bool? {
        switch any {
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue }
            return n.doubleValue != 0
        case let s as String:
            switch s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "yes", "1", "done", "已完成": return true
            case "false", "no", "0", "undone", "未完成": return false
            default: return nil
            }
        default:
            return nil
        }
    }

    private static func stringList(_ any: Any?) -> [String] {
        guard let any else { return [] }
        if let s = stringValue(any) { return [s] }
        guard let array = any as? [Any] else { return [] }
        return array.compactMap { item in
            if let s = stringValue(item) { return s }
            if let dict = item as? [String: Any] {
                let parts = dict.values.compactMap { stringValue($0) }.filter { !$0.isEmpty }
                return parts.isEmpty ? nil : parts.joined(separator: "：")
            }
            return nil
        }
    }

    public static func parse(_ text: String, goals: [Goal], roadmap: Roadmap?) throws -> ParsedReport {
        let cleaned = stripFences(text)
        guard let data = cleaned.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data),
              let root = obj as? [String: Any] else {
            throw InspectorError.invalidJSON(String(cleaned.prefix(200)))
        }

        let summary = (stringValue(root["summary"]) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        var grade = ""
        var comment = ""
        if let lv = (root["learning_volume"] as? [String: Any]) ?? (root["recent_learning_volume"] as? [String: Any]) {
            grade = stringValue(lv["grade"]) ?? stringValue(lv["rating"]) ?? stringValue(lv["level"]) ?? ""
            comment = stringValue(lv["comment"]) ?? ""
            if comment.isEmpty, let evidence = lv["evidence"] {
                comment = stringList(evidence).joined(separator: "；")
            }
        } else if let lvText = stringValue(root["learning_volume"]) {
            comment = lvText
        }
        grade = grade.trimmingCharacters(in: .whitespacesAndNewlines)
        comment = comment.trimmingCharacters(in: .whitespacesAndNewlines)

        let rawFindings = root["findings"] ?? root["suggestions"] ?? root["observations"] ?? root["key_risks"]
        let findings = stringList(rawFindings)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(5)

        var goalSuggestions: [GoalSuggestion] = []
        let goalTitles = goals.map(\.title)
        let goalArrays: [Any] = (root["goal_updates"] as? [Any] ?? []) + (root["goal_progress_advice"] as? [Any] ?? [])
        for case let item as [String: Any] in goalArrays {
            let title = stringValue(item["goal"]) ?? stringValue(item["title"]) ?? stringValue(item["goal_title"]) ?? ""
            guard let idx = TitleMatch.index(of: title, in: goalTitles) else { continue }
            guard let raw = doubleValue(item["suggested_progress"])
                ?? doubleValue(item["progress"])
                ?? doubleValue(item["suggestedProgress"])
                ?? doubleValue(item["percent"]) else { continue }
            var value = raw
            if value > 1.0 {
                // 容忍写成百分数（如 60 / "60%"）；1 到 2 之间视为小数略微越界，直接夹到 1
                value = value <= 2.0 ? 1.0 : value / 100.0
            }
            let clamped = min(max(value, 0), 1)
            let snapped = (clamped * 20).rounded() / 20
            if snapped == goals[idx].progress { continue }
            let reason = (stringValue(item["reason"]) ?? stringValue(item["advice"]) ?? stringValue(item["comment"]) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if goalSuggestions.contains(where: { $0.goalID == goals[idx].id }) { continue }
            goalSuggestions.append(GoalSuggestion(
                goalID: goals[idx].id,
                goalTitle: goals[idx].title,
                suggestedProgress: snapped,
                reason: reason
            ))
        }

        var roadmapSuggestions: [RoadmapSuggestion] = []
        if let roadmap {
            let stageTitles = roadmap.stages.map(\.title)
            for case let item as [String: Any] in (root["roadmap_updates"] as? [Any] ?? []) {
                let stageRaw = stringValue(item["stage"]) ?? stringValue(item["stage_title"]) ?? ""
                let itemRaw = stringValue(item["item"]) ?? stringValue(item["item_title"]) ?? stringValue(item["title"]) ?? ""
                guard let si = TitleMatch.index(of: stageRaw, in: stageTitles) else { continue }
                let stage = roadmap.stages[si]
                guard let ii = TitleMatch.index(of: itemRaw, in: stage.items.map(\.title)) else { continue }
                guard let done = boolValue(item["suggested_done"]) ?? boolValue(item["done"]) else { continue }
                let reason = (stringValue(item["reason"]) ?? stringValue(item["advice"]) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if roadmapSuggestions.contains(where: { $0.itemID == stage.items[ii].id }) { continue }
                roadmapSuggestions.append(RoadmapSuggestion(
                    stageTitle: stage.title,
                    itemTitle: stage.items[ii].title,
                    itemID: stage.items[ii].id,
                    suggestedDone: done,
                    reason: reason
                ))
            }
        }

        return ParsedReport(
            summary: summary.isEmpty ? "（模型未给出总结）" : summary,
            grade: grade.isEmpty ? "—" : grade,
            comment: comment,
            findings: Array(findings),
            goalSuggestions: goalSuggestions,
            roadmapSuggestions: roadmapSuggestions
        )
    }
}

// MARK: - Inspection engine

public struct InspectionOutcome {
    public var report: InspectionReport?
    public var newState: RuntimeState
    public var systemPrompt: String
    public var userPrompt: String
    public var skippedNoChanges: Bool
}

public struct InspectorEngine: Sendable {
    public var config: AppConfig
    public var calendar: Calendar
    public var promptOverrideURL: URL?
    public var source: NotesSource?

    public init(
        config: AppConfig,
        calendar: Calendar = .current,
        promptOverrideURL: URL? = AppPaths.promptFile,
        source: NotesSource? = nil
    ) {
        self.config = config
        self.calendar = calendar
        self.promptOverrideURL = promptOverrideURL
        self.source = source
    }

    private var notesPrefix: String {
        config.notesPath.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private func filterNotesPath(_ files: [GitHubFileChange]) -> [GitHubFileChange] {
        let prefix = notesPrefix
        guard !prefix.isEmpty else { return files }
        return files.filter { $0.filename == prefix || $0.filename.hasPrefix(prefix + "/") }
    }

    public func inspect(
        goals: [Goal],
        roadmap: Roadmap?,
        todos: [Todo] = [],
        profile: String = "",
        state: RuntimeState,
        now: Date = Date(),
        llm: LLMCompleting? = nil,
        dryRun: Bool = false
    ) async throws -> InspectionOutcome {
        let source = try self.source ?? NotesSourceFactory.make(config: config)
        let delta = try await source.delta(
            since: state.lastInspectionAt,
            lookbackDays: config.lookbackDays,
            now: now
        )

        let files = filterNotesPath(delta.files)
        // notesPath 过滤后没有笔记变更时也不调 LLM、不产出报告，直接跳过并推进时间水位
        if delta.isEmpty || (!notesPrefix.isEmpty && files.isEmpty) {
            var newState = state
            newState.lastInspectionAt = now
            return InspectionOutcome(
                report: nil,
                newState: newState,
                systemPrompt: "",
                userPrompt: "",
                skippedNoChanges: true
            )
        }

        let metrics = InspectionContextBuilder.metrics(
            commits: delta.commits,
            files: files,
            firstRun: delta.firstRun,
            now: now,
            calendar: calendar
        )

        let excerptPaths = InspectionContextBuilder.candidateExcerptPaths(
            files: files,
            limit: min(max(0, config.maxFileExcerpts), 30)
        )
        var excerpts: [FileExcerpt] = []
        for path in excerptPaths {
            if let text = try? await source.fileText(path: path, ref: delta.head) {
                excerpts.append(FileExcerpt(
                    path: path,
                    text: InspectionContextBuilder.excerpt(text: text, maxLines: max(1, config.excerptLines))
                ))
            }
        }

        let override = promptOverrideURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        let system = PromptBuilder.systemPrompt(override: override)
        let scopeNote: String? = notesPrefix.isEmpty
            ? delta.note
            : [delta.note, "文件变更仅统计目录「\(notesPrefix)」下的内容；提交列表为全仓库提交。"].compactMap { $0 }.joined(separator: " ")
        let user = PromptBuilder.inspectionUser(
            now: now,
            goals: goals,
            roadmap: roadmap,
            todos: todos,
            profile: profile,
            metrics: metrics,
            commits: delta.commits,
            files: files,
            excerpts: excerpts,
            lookbackDays: config.lookbackDays,
            since: state.lastInspectionAt,
            note: scopeNote
        )

        if dryRun {
            return InspectionOutcome(
                report: nil,
                newState: state,
                systemPrompt: system,
                userPrompt: user,
                skippedNoChanges: false
            )
        }

        let client = llm ?? DeepSeekClient(config: config)
        let response = try await client.complete(system: system, user: user, jsonMode: true)
        let parsed = try ReportParser.parse(response, goals: goals, roadmap: roadmap)

        let report = InspectionReport(
            createdAt: now,
            summary: parsed.summary,
            grade: parsed.grade,
            learningComment: parsed.comment,
            findings: parsed.findings,
            metrics: metrics,
            goalSuggestions: parsed.goalSuggestions,
            roadmapSuggestions: parsed.roadmapSuggestions,
            sourceNote: scopeNote
        )
        var newState = state
        newState.lastCheckedSHA = delta.head
        newState.lastInspectionAt = now
        return InspectionOutcome(
            report: report,
            newState: newState,
            systemPrompt: system,
            userPrompt: user,
            skippedNoChanges: false
        )
    }
}

// MARK: - Scheduler

public enum InspectionScheduler {
    public static func isDue(
        now: Date,
        lastInspectionAt: Date?,
        hour: Int,
        minute: Int,
        calendar: Calendar = .current
    ) -> Bool {
        let todayScheduled = calendar.date(
            bySettingHour: min(max(hour, 0), 23),
            minute: min(max(minute, 0), 59),
            second: 0,
            of: now
        ) ?? now
        guard now >= todayScheduled else { return false }
        guard let last = lastInspectionAt else { return true }
        return last < todayScheduled
    }

    /// 在 isDue 基础上叠加失败退避：失败后按 5 / 15 / 60 分钟重试，同一排班时段最多重试 3 次，避免每 30s 打满重试。
    public static func isAutoDue(
        now: Date,
        lastInspectionAt: Date?,
        lastInspectionAttemptAt: Date?,
        inspectionFailureCount: Int?,
        hour: Int,
        minute: Int,
        calendar: Calendar = .current
    ) -> Bool {
        guard isDue(now: now, lastInspectionAt: lastInspectionAt, hour: hour, minute: minute, calendar: calendar) else {
            return false
        }
        let failures = inspectionFailureCount ?? 0
        guard failures > 0, let lastAttempt = lastInspectionAttemptAt else { return true }
        let todayScheduled = calendar.date(
            bySettingHour: min(max(hour, 0), 23),
            minute: min(max(minute, 0), 59),
            second: 0,
            of: now
        ) ?? now
        guard failures <= 3 else {
            return lastAttempt < todayScheduled
        }
        let delays: [TimeInterval] = [300, 900, 3600]
        return now >= lastAttempt.addingTimeInterval(delays[failures - 1])
    }
}
