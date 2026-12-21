import Foundation

// MARK: - Title matching

public enum TitleMatch {
    public static func normalize(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "")
    }

    /// 先精确匹配（规范化后），再退化到唯一的包含匹配；有歧义返回 nil。
    public static func index(of query: String, in titles: [String]) -> Int? {
        let q = normalize(query)
        guard !q.isEmpty else { return nil }
        if let exact = titles.firstIndex(where: { normalize($0) == q }) {
            return exact
        }
        let ql = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let fuzzy = titles.indices.filter { i in
            let t = titles[i].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !t.isEmpty else { return false }
            return t.contains(ql) || ql.contains(t)
        }
        return fuzzy.count == 1 ? fuzzy[0] : nil
    }
}

// MARK: - Errors

public enum InspectorError: LocalizedError {
    case notConfigured(String)
    case invalidJSON(String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured(let m): return m
        case .invalidJSON(let body): return "模型返回的不是有效 JSON：\(body)"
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
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false).prefix(maxLines) {
            lines.append(String(raw.prefix(maxLineChars)))
        }
        let joined = lines.joined(separator: "\n")
        return String(joined.prefix(maxTotalChars))
    }
}

// MARK: - Prompts

public enum PromptBuilder {
    public static let defaultSystemPrompt = """
    你是一个严谨的学习与项目进展分析师。根据用户提供的客观数据和笔记摘要，评估其近期学习量，并为现有目标给出进度建议。你只输出一个 JSON 对象，不要输出任何其他文字或代码块标记。
    """

    public static func systemPrompt(override: String?) -> String {
        if let override, !override.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return override
        }
        return defaultSystemPrompt
    }

    private static func shortDate(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    public static func inspectionUser(
        now: Date,
        goals: [Goal],
        roadmap: Roadmap?,
        metrics: InspectionMetrics,
        commits: [GitHubCommit],
        files: [GitHubFileChange],
        excerpts: [FileExcerpt],
        firstRun: Bool,
        lookbackDays: Int
    ) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        var out = ""
        out += "## 当前时间\n\(df.string(from: now))\n\n"

        out += "## 现有目标（标题 | 截止日期 | 当前进度）\n"
        if goals.isEmpty {
            out += "（无）\n"
        } else {
            for g in goals {
                let dl = g.deadline.map { shortDate($0) } ?? "无"
                out += "- \(g.title) | \(dl) | \(Int((g.progress * 100).rounded()))%\n"
            }
        }
        out += "\n"

        if let roadmap, !roadmap.stages.isEmpty {
            out += "## 学习路线：\(roadmap.title)\n"
            for stage in roadmap.stages {
                out += "- 阶段「\(stage.title)」\n"
                for item in stage.items {
                    out += "  - [\(item.isDone ? "x" : " ")] \(item.title)\n"
                }
            }
            out += "\n"
        }

        out += "## 本次巡检范围\n"
        out += firstRun ? "首次巡检，回看最近 \(lookbackDays) 天\n" : "上次巡检以来的增量\n"
        out += "\n## 客观统计（由程序计算，可信）\n"
        out += "提交数 \(metrics.commits) · 活跃天数 \(metrics.activeDays) · 新增 \(metrics.additions) 行 · 删除 \(metrics.deletions) 行 · 变更文件 \(metrics.filesChanged) 个\n"
        if !metrics.topPaths.isEmpty {
            out += "主要改动位置：\(metrics.topPaths.joined(separator: "；"))\n"
        }
        out += "\n"

        if !commits.isEmpty {
            out += "## 最近提交（最多 60 条）\n"
            for c in commits.prefix(60) {
                let d = c.date.map { shortDate($0) } ?? "?"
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
        根据以上客观数据与笔记内容：
        1. 总结本期进展（summary，不超过 60 字）。
        2. 评价近期学习量（learning_volume.grade 用 A/B/C/D 等级，comment 不超过 100 字）。
        3. 给出 0-5 条观察或建议（findings）。
        4. 若某个现有目标确有进展，可给出建议进度（goal_updates：goal 必须原样使用「现有目标」中的标题，suggested_progress 为 0-1 小数，reason 不超过 50 字）；没有进展就不要给。
        5. 若学习路线中有条目看起来已完成/未完成，可给出 roadmap_updates（stage/item 原样使用路线图中标题，suggested_done 为 true/false，reason 不超过 50 字）；没有就留空数组。

        ## 输出 JSON 格式（只输出该 JSON）
        {"summary":"...","learning_volume":{"grade":"B","comment":"..."},"findings":["..."],"goal_updates":[{"goal":"...","suggested_progress":0.6,"reason":"..."}],"roadmap_updates":[{"stage":"...","item":"...","suggested_done":true,"reason":"..."}]}
        """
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
    private struct Learning: Decodable {
        var grade: String?
        var comment: String?

        enum CodingKeys: String, CodingKey { case grade, comment }

        init(from decoder: Decoder) throws {
            if let single = try? decoder.singleValueContainer(), let s = try? single.decode(String.self) {
                grade = ""
                comment = s
                return
            }
            let c = try decoder.container(keyedBy: CodingKeys.self)
            grade = try c.decodeIfPresent(String.self, forKey: .grade)
            comment = try c.decodeIfPresent(String.self, forKey: .comment)
        }
    }

    private struct GoalUpdate: Decodable {
        var goal: String?
        var suggestedProgress: Double?
        var reason: String?
    }

    private struct RoadmapUpdate: Decodable {
        var stage: String?
        var item: String?
        var suggestedDone: Bool?
        var reason: String?
    }

    private struct DTO: Decodable {
        var summary: String?
        var learningVolume: Learning?
        var findings: [String]?
        var goalUpdates: [GoalUpdate]?
        var roadmapUpdates: [RoadmapUpdate]?
    }

    public static func stripFences(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = trimmed.range(of: "```") {
            let afterStart = trimmed[start.upperBound...]
            if let newline = afterStart.firstIndex(of: "\n") {
                let body = afterStart[newline...].dropFirst()
                if let end = body.range(of: "```", options: .backwards) {
                    return String(body[..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }
        if let first = trimmed.firstIndex(of: "{"), let last = trimmed.lastIndex(of: "}") {
            return String(trimmed[first...last])
        }
        return trimmed
    }

    public static func parse(_ text: String, goals: [Goal], roadmap: Roadmap?) throws -> ParsedReport {
        let cleaned = stripFences(text)
        guard let data = cleaned.data(using: .utf8) else {
            throw InspectorError.invalidJSON(String(cleaned.prefix(200)))
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let dto: DTO
        do {
            dto = try decoder.decode(DTO.self, from: data)
        } catch {
            throw InspectorError.invalidJSON(String(cleaned.prefix(200)))
        }

        let goalTitles = goals.map(\.title)
        var goalSuggestions: [GoalSuggestion] = []
        for u in dto.goalUpdates ?? [] {
            guard let raw = u.goal, let progress = u.suggestedProgress else { continue }
            guard let idx = TitleMatch.index(of: raw, in: goalTitles) else { continue }
            let clamped = min(max(progress, 0), 1)
            let snapped = (clamped * 20).rounded() / 20
            goalSuggestions.append(GoalSuggestion(
                goalID: goals[idx].id,
                goalTitle: goals[idx].title,
                suggestedProgress: snapped,
                reason: (u.reason ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            ))
        }

        var roadmapSuggestions: [RoadmapSuggestion] = []
        if let roadmap {
            let stageTitles = roadmap.stages.map(\.title)
            for u in dto.roadmapUpdates ?? [] {
                guard let stageRaw = u.stage, let itemRaw = u.item else { continue }
                guard let si = TitleMatch.index(of: stageRaw, in: stageTitles) else { continue }
                let stage = roadmap.stages[si]
                let itemTitles = stage.items.map(\.title)
                guard let ii = TitleMatch.index(of: itemRaw, in: itemTitles) else { continue }
                roadmapSuggestions.append(RoadmapSuggestion(
                    stageTitle: stage.title,
                    itemTitle: stage.items[ii].title,
                    itemID: stage.items[ii].id,
                    suggestedDone: u.suggestedDone ?? true,
                    reason: (u.reason ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                ))
            }
        }

        let summary = (dto.summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let grade = (dto.learningVolume?.grade ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let comment = (dto.learningVolume?.comment ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let findings = (dto.findings ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(5)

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

public struct InspectorEngine {
    public var config: AppConfig
    public var github: GitHubAPI
    public var calendar: Calendar
    public var promptOverrideURL: URL?

    public init(
        config: AppConfig,
        github: GitHubAPI = GitHubClient(),
        calendar: Calendar = .current,
        promptOverrideURL: URL? = AppPaths.promptFile
    ) {
        self.config = config
        self.github = github
        self.calendar = calendar
        self.promptOverrideURL = promptOverrideURL
    }

    private var token: String? {
        let t = config.githubToken.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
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
        state: RuntimeState,
        now: Date = Date(),
        llm: LLMCompleting? = nil,
        dryRun: Bool = false
    ) async throws -> InspectionOutcome {
        let repo = config.repo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !repo.isEmpty else { throw InspectorError.notConfigured("GitHub 仓库未配置") }

        let head = try await github.headSHA(repo: repo, branch: config.branch, token: token)

        var commits: [GitHubCommit] = []
        var files: [GitHubFileChange] = []
        var firstRun = false

        if let base = state.lastCheckedSHA {
            if base == head {
                let metrics = InspectionMetrics(windowEnd: now, firstRun: false)
                let report = InspectionReport(
                    createdAt: now,
                    summary: "自上次巡检以来没有新的笔记提交。",
                    grade: "—",
                    learningComment: "本周期笔记仓库没有新提交，如果有学习但没记笔记，可以考虑补记。",
                    findings: [],
                    metrics: metrics
                )
                var newState = state
                newState.lastInspectionAt = now
                return InspectionOutcome(
                    report: dryRun ? nil : report,
                    newState: newState,
                    systemPrompt: "",
                    userPrompt: "",
                    skippedNoChanges: true
                )
            }
            do {
                let cmp = try await github.compare(repo: repo, base: base, head: head, token: token)
                commits = cmp.commits
                files = cmp.files
            } catch {
                // base 可能因 force-push 已不存在，退化为首次巡检
                firstRun = true
            }
        } else {
            firstRun = true
        }

        if firstRun {
            let since = calendar.date(byAdding: .day, value: -max(1, config.lookbackDays), to: now) ?? now
            commits = (try? await github.commits(repo: repo, branch: config.branch, since: since, token: token)) ?? []
            if let oldest = commits.last,
               let parents = try? await github.commitParents(repo: repo, sha: oldest.sha, token: token),
               let parent = parents.first,
               let cmp = try? await github.compare(repo: repo, base: parent, head: head, token: token) {
                files = cmp.files
                if commits.isEmpty { commits = cmp.commits }
            }
        }

        files = filterNotesPath(files)
        let metrics = InspectionContextBuilder.metrics(
            commits: commits,
            files: files,
            firstRun: firstRun,
            now: now,
            calendar: calendar
        )

        let excerptPaths = InspectionContextBuilder.candidateExcerptPaths(
            files: files,
            limit: min(max(0, config.maxFileExcerpts), 30)
        )
        var excerpts: [FileExcerpt] = []
        for path in excerptPaths {
            if let text = try? await github.fileText(repo: repo, path: path, ref: head, token: token) {
                excerpts.append(FileExcerpt(
                    path: path,
                    text: InspectionContextBuilder.excerpt(text: text, maxLines: max(1, config.excerptLines))
                ))
            }
        }

        let override = promptOverrideURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        let system = PromptBuilder.systemPrompt(override: override)
        let user = PromptBuilder.inspectionUser(
            now: now,
            goals: goals,
            roadmap: roadmap,
            metrics: metrics,
            commits: commits,
            files: files,
            excerpts: excerpts,
            firstRun: firstRun,
            lookbackDays: config.lookbackDays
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
            roadmapSuggestions: parsed.roadmapSuggestions
        )
        var newState = state
        newState.lastCheckedSHA = head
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
}
