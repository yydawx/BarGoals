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
    private struct DTO: Decodable {
        struct Item: Decodable {
            var title: String?
            var minutes: Double?
            var reason: String?
        }
        var summary: String?
        var todos: [Item]?
    }

    public static func parse(_ text: String) throws -> ParsedTodoPlan {
        let cleaned = ReportParser.stripFences(text)
        guard let data = cleaned.data(using: .utf8),
              let dto = try? JSONDecoder().decode(DTO.self, from: data) else {
            throw InspectorError.invalidJSON(String(cleaned.prefix(200)))
        }
        var items: [PlannedTodoItem] = []
        for raw in dto.todos ?? [] {
            let title = (raw.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            let minutes = raw.minutes.map { Int(min(max($0.rounded(), 0), 480)) }
            let reason = (raw.reason ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            items.append(PlannedTodoItem(title: title, minutes: minutes, reason: reason.isEmpty ? nil : reason))
            if items.count >= 12 { break }
        }
        guard !items.isEmpty else {
            throw InspectorError.invalidJSON("没有解析到任何待办：\(cleaned.prefix(120))")
        }
        let summary = (dto.summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return ParsedTodoPlan(summary: summary.isEmpty ? "今日计划" : summary, items: items)
    }
}
