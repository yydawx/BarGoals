import Foundation

public struct PlannedTodoItem: Codable, Equatable, Identifiable {
    public var id: UUID
    public var title: String
    public var minutes: Int?
    public var reason: String?

    public init(id: UUID = UUID(), title: String, minutes: Int? = nil, reason: String? = nil) {
        self.id = id
        self.title = title
        self.minutes = minutes
        self.reason = reason
    }
}

public struct TodoPlan: Equatable {
    public var id: UUID
    public var createdAt: Date
    public var summary: String
    public var items: [PlannedTodoItem]

    public init(id: UUID = UUID(), createdAt: Date = Date(), summary: String, items: [PlannedTodoItem]) {
        self.id = id
        self.createdAt = createdAt
        self.summary = summary
        self.items = items
    }
}

public struct ParsedTodoPlan: Equatable {
    public var summary: String
    public var items: [PlannedTodoItem]
}

public enum TodoPlannerPromptBuilder {
    public static let system = "你是一个务实的每日计划助手。根据用户的目标、学习路线、已有待办和今日可用空闲时间，规划今天要完成的具体待办。只输出一个 JSON 对象，不要输出任何其他文字或代码块标记。"
    public static let defaultPromptHint = "按默认策略：优先推进最紧迫的目标与学习路线中尚未完成的条目；任务要具体可执行；单条预估 15-60 分钟。"

    public static func user(
        now: Date,
        goals: [Goal],
        roadmap: Roadmap?,
        activeTodos: [Todo],
        freeMinutes: Int,
        userPrompt: String
    ) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        var out = "## 当前时间\n\(df.string(from: now))\n\n"
        out += "## 今日可空闲时间\n\(freeMinutes) 分钟\n\n"

        let extra = userPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        out += "## 用户补充要求\n\(extra.isEmpty ? "（无）" : extra)\n"
        if extra.isEmpty {
            out += defaultPromptHint + "\n"
        }
        out += "\n"

        out += "## 现有目标（标题 | 截止日期 | 当前进度）\n"
        if goals.isEmpty {
            out += "（无）\n"
        } else {
            let dayFormatter = DateFormatter()
            dayFormatter.dateFormat = "yyyy-MM-dd"
            for g in goals {
                let deadline = g.deadline.map { dayFormatter.string(from: $0) } ?? "无"
                out += "- \(g.title) | \(deadline) | \(Int((g.progress * 100).rounded()))%\n"
            }
        }
        out += "\n"

        if let roadmap, !roadmap.stages.isEmpty {
            var lines: [String] = []
            for stage in roadmap.stages {
                let pending = stage.items.filter { !$0.isDone }
                if pending.isEmpty { continue }
                lines.append("- 阶段「\(stage.title)」")
                for item in pending.prefix(8) {
                    lines.append("  - \(item.title)")
                }
            }
            if !lines.isEmpty {
                out += "## 学习路线：\(roadmap.title)（尚未完成的条目）\n"
                out += lines.joined(separator: "\n") + "\n\n"
            }
        }

        if !activeTodos.isEmpty {
            out += "## 今天还没完成的待办（已存在，不要重复规划）\n"
            for t in activeTodos.prefix(20) {
                out += "- \(t.title)\n"
            }
            out += "\n"
        }

        out += """
        ## 任务
        规划 2-8 条今天要做的具体待办，预估总时间不超过 \(freeMinutes) 分钟；优先考虑有截止日期或临近截止的目标，以及学习路线中尚未完成的条目；不要与「今天还没完成的待办」重复。

        ## 输出 JSON 格式（只输出该 JSON）
        {"summary":"一句话计划说明（不超过 40 字）","todos":[{"title":"具体可执行的待办","minutes":30,"reason":"为什么做（30 字内）"}]}
        """
        return out
    }
}

public enum TodoPlanParser {
    public static func parse(_ text: String) throws -> ParsedTodoPlan {
        let cleaned = ReportParser.stripFences(text)
        guard let data = cleaned.data(using: .utf8) else {
            throw InspectorError.invalidJSON(String(cleaned.prefix(200)))
        }
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw InspectorError.invalidJSON(String(cleaned.prefix(200)))
        }
        let rawItems = root["todos"] as? [Any] ?? []
        var items: [PlannedTodoItem] = []
        for case let raw as [String: Any] in rawItems {
            let title = ((raw["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            guard !items.contains(where: { TitleMatch.normalize($0.title) == TitleMatch.normalize(title) }) else { continue }
            let minutes = parseMinutes(raw["minutes"])
            let reason = ((raw["reason"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            items.append(PlannedTodoItem(title: title, minutes: minutes, reason: reason.isEmpty ? nil : reason))
            if items.count >= 8 { break }
        }
        guard !items.isEmpty else {
            throw InspectorError.invalidJSON("没有解析到任何待办：\(cleaned.prefix(120))")
        }
        let summary = ((root["summary"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return ParsedTodoPlan(summary: summary.isEmpty ? "今日计划" : summary, items: items)
    }

    private static func parseMinutes(_ any: Any?) -> Int? {
        var value: Double?
        switch any {
        case let n as NSNumber:
            if CFGetTypeID(n) != CFBooleanGetTypeID() { value = n.doubleValue }
        case let s as String:
            if let direct = Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) {
                value = direct
            } else {
                let range = s.range(of: #"\d+(\.\d+)?"#, options: .regularExpression)
                if let range { value = Double(s[range]) }
            }
        default:
            break
        }
        guard let value, value.isFinite else { return nil }
        return Int(min(max(value.rounded(), 0), 480))
    }

    /// 今日空闲小时解析：拒绝 NaN/Inf/超范围值并先在 Double 域夹取，避免 Int 转换溢出崩溃。
    public static func freeMinutes(from input: String) -> Int {
        let raw = Double(input.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 2
        let hours = raw.isFinite ? min(max(raw, 0), 12) : 2
        return max(10, min(Int((hours * 60).rounded()), 720))
    }
}
