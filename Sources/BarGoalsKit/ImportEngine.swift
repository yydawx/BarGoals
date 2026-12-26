import Foundation

// MARK: - Import spec (LLM 输出)

public struct ImportGoalSpec: Codable, Equatable {
    public var title: String
    public var deadline: String?
}

public struct ImportItemSpec: Codable, Equatable {
    public var title: String
    public var done: Bool?
    public var note: String?

    public init(title: String, done: Bool? = nil, note: String? = nil) {
        self.title = title
        self.done = done
        self.note = note
    }
}

public struct ImportStageSpec: Codable, Equatable {
    public var title: String
    public var items: [ImportItemSpec]?
}

public struct ImportRoadmapSpec: Codable, Equatable {
    public var title: String?
    public var stages: [ImportStageSpec]?
}

public struct ImportSpec: Codable, Equatable {
    public var goals: [ImportGoalSpec]?
    public var roadmap: ImportRoadmapSpec?
}

public enum ImportParser {
    public static func parse(_ text: String) throws -> ImportSpec {
        let cleaned = ReportParser.stripFences(text)
        guard let data = cleaned.data(using: .utf8) else {
            throw InspectorError.invalidJSON(String(cleaned.prefix(200)))
        }
        let obj: Any
        do {
            obj = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw InspectorError.invalidJSON(String(cleaned.prefix(200)))
        }
        guard let root = obj as? [String: Any] else {
            throw InspectorError.schemaMismatch("顶层应为 JSON 对象")
        }

        var goals: [ImportGoalSpec] = []
        if let rawGoals = root["goals"] as? [Any] {
            for case let dict as [String: Any] in rawGoals {
                guard let title = string(dict["title"]) ?? string(dict["goal"]), !title.isEmpty else { continue }
                let deadline = string(dict["deadline"])
                goals.append(ImportGoalSpec(title: title, deadline: deadline?.lowercased() == "null" ? nil : deadline))
            }
        }

        var roadmapSpec: ImportRoadmapSpec?
        if let rm = root["roadmap"] as? [String: Any] {
            var stages: [ImportStageSpec] = []
            for case let st as [String: Any] in (rm["stages"] as? [Any] ?? []) {
                guard let stageTitle = string(st["title"] ?? st["stage"]), !stageTitle.isEmpty else { continue }
                var items: [ImportItemSpec] = []
                for case let it as [String: Any] in (st["items"] as? [Any] ?? []) {
                    guard let itemTitle = string(it["title"] ?? it["item"]), !itemTitle.isEmpty else { continue }
                    items.append(ImportItemSpec(
                        title: itemTitle,
                        done: bool(it["done"]),
                        note: noteText(it["note"] ?? it["acceptance"])
                    ))
                }
                stages.append(ImportStageSpec(title: stageTitle, items: items))
            }
            roadmapSpec = ImportRoadmapSpec(title: string(rm["title"]), stages: stages)
        }

        if goals.isEmpty && (roadmapSpec?.stages?.isEmpty ?? true) {
            throw InspectorError.schemaMismatch("没有解析到任何非空目标或路线图条目")
        }
        return ImportSpec(goals: goals, roadmap: roadmapSpec)
    }

    private static func string(_ any: Any?) -> String? {
        switch any {
        case let s as String: return s.trimmingCharacters(in: .whitespacesAndNewlines)
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            return n.stringValue
        default: return nil
        }
    }

    private static func bool(_ any: Any?) -> Bool? {
        switch any {
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue }
            return n.doubleValue != 0
        case let s as String:
            switch s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "yes", "1": return true
            case "false", "no", "0": return false
            default: return nil
            }
        default: return nil
        }
    }

    private static func noteText(_ any: Any?) -> String? {
        if let arr = any as? [Any] {
            let parts = arr.compactMap { string($0) }.filter { !$0.isEmpty }
            return parts.isEmpty ? nil : parts.joined(separator: "\n")
        }
        return string(any).flatMap { $0.isEmpty ? nil : $0 }
    }
}

// MARK: - Import prompts

public enum ImportPromptBuilder {
    public static let system = "你是学习计划整理助手。从用户提供的自由格式文档中抽取学习目标和学习路线图（阶段与条目）。只输出一个 JSON 对象，不要输出其他文字或代码块。"

    public static func user(fileText: String, existingGoals: [Goal], roadmap: Roadmap?) -> String {
        var out = ""
        out += "## 文档内容（可能被截断）\n\(fileText)\n\n"
        out += "## 现有目标（供参考，不要重复创建）\n"
        if existingGoals.isEmpty {
            out += "（无）\n"
        } else {
            for g in existingGoals { out += "- \(g.title)\n" }
        }
        if let roadmap {
            out += "\n## 现有路线图：\(roadmap.title)（供参考，不要重复创建）\n"
            for stage in roadmap.stages {
                out += "- 阶段「\(stage.title)」：\(stage.items.map(\.title).joined(separator: "、"))\n"
            }
        }
        out += """

        ## 任务
        抽取文档中的学习目标（goals）和学习路线图（roadmap：阶段 stages → 条目 items）。
        规则：
        - 尽量使用原文表述，标题要简洁。
        - deadline 用 "YYYY-MM-DD" 或 null（无法确定时）。
        - 文档里没有路线图就省略 roadmap 字段；没有目标就给空数组。
        - 已有目标/阶段/条目不要重复创建；但如果文档为某个已有条目提供了子要点、验收标准等补充说明，可以照常输出该条目并带上 note（只会更新它的备注）。
        - 条目下的子要点、验收标准、补充说明等细节放进该条目的 note 字段（一段文本），不要拆成同级条目或丢弃；没有就省略。

        ## 输出 JSON 格式（只输出该 JSON）
        {"goals":[{"title":"...","deadline":"YYYY-MM-DD 或 null"}],"roadmap":{"title":"路线图标题","stages":[{"title":"阶段名","items":[{"title":"条目","note":"可选：子要点/验收标准"}]}]}}
        """
        return out
    }
}

// MARK: - Merge plan

public struct ImportGoalDraft: Equatable {
    public var title: String
    public var deadline: Date?
}

public struct GoalDeadlineUpdate: Equatable {
    public var goalID: UUID
    public var title: String
    public var deadline: Date?
}

public struct ImportItemDraft: Equatable {
    public var title: String
    public var done: Bool
    public var note: String?

    public init(title: String, done: Bool, note: String? = nil) {
        self.title = title
        self.done = done
        self.note = note
    }
}

public struct ImportStageDraft: Equatable {
    public var title: String
    public var items: [ImportItemDraft]
}

public struct ImportItemAdd: Equatable {
    public var stageID: UUID
    public var stageTitle: String
    public var title: String
    public var note: String?

    public init(stageID: UUID, stageTitle: String, title: String, note: String? = nil) {
        self.stageID = stageID
        self.stageTitle = stageTitle
        self.title = title
        self.note = note
    }
}

public struct ItemNoteUpdate: Equatable {
    public var itemID: UUID
    public var stageTitle: String
    public var itemTitle: String
    public var note: String
}

public struct ImportPlan: Equatable {
    public var goalAdds: [ImportGoalDraft] = []
    public var goalDeadlineUpdates: [GoalDeadlineUpdate] = []
    public var roadmapTitleChange: String? = nil
    public var stageAdds: [ImportStageDraft] = []
    public var itemAdds: [ImportItemAdd] = []
    public var itemNoteUpdates: [ItemNoteUpdate] = []
    public var summaryLines: [String] = []

    public init() {}

    public var hasChanges: Bool {
        !(goalAdds.isEmpty && goalDeadlineUpdates.isEmpty && roadmapTitleChange == nil && stageAdds.isEmpty && itemAdds.isEmpty && itemNoteUpdates.isEmpty)
    }
}

public enum ImportMerger {
    public static func parseDeadline(_ s: String?, calendar: Calendar = .current) -> Date? {
        guard let raw = s?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if raw.lowercased() == "null" { return nil }
        for format in ["yyyy-MM-dd", "yyyy/MM/dd"] {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.calendar = Calendar(identifier: .gregorian)
            f.timeZone = calendar.timeZone
            f.dateFormat = format
            f.isLenient = false
            if let d = f.date(from: raw) {
                return calendar.startOfDay(for: d)
            }
        }
        return nil
    }

    private static func cleanNote(_ note: String?) -> String? {
        guard let trimmed = note?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func formatDay(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    public static func makePlan(
        spec: ImportSpec,
        goals: [Goal],
        roadmap: Roadmap?,
        calendar: Calendar = .current
    ) -> ImportPlan {
        var plan = ImportPlan()

        // Goals
        let existingGoalTitles = goals.map(\.title)
        for g in spec.goals ?? [] {
            let title = g.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            let deadline = parseDeadline(g.deadline, calendar: calendar)
            if let idx = TitleMatch.index(of: title, in: existingGoalTitles) {
                if let deadline {
                    let existing = goals[idx]
                    let sameDay = existing.deadline.map { calendar.isDate($0, inSameDayAs: deadline) } ?? false
                    if !sameDay {
                        plan.goalDeadlineUpdates.append(GoalDeadlineUpdate(goalID: existing.id, title: existing.title, deadline: deadline))
                    }
                }
            } else if !plan.goalAdds.contains(where: { TitleMatch.normalize($0.title) == TitleMatch.normalize(title) }) {
                plan.goalAdds.append(ImportGoalDraft(title: title, deadline: deadline))
            }
        }

        // Roadmap
        if let rs = spec.roadmap {
            let title = (rs.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty, roadmap?.title != title {
                plan.roadmapTitleChange = title
            }
            for st in rs.stages ?? [] {
                let stageTitle = st.title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !stageTitle.isEmpty else { continue }
                if let existingStage = roadmap?.stages.first(where: { TitleMatch.normalize($0.title) == TitleMatch.normalize(stageTitle) }) {
                    let existingItems = existingStage.items.map(\.title)
                    for item in st.items ?? [] {
                        let itemTitle = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !itemTitle.isEmpty else { continue }
                        if let idx = TitleMatch.index(of: itemTitle, in: existingItems) {
                            let existing = existingStage.items[idx]
                            if let note = cleanNote(item.note), existing.note != note,
                               !plan.itemNoteUpdates.contains(where: { $0.itemID == existing.id }) {
                                plan.itemNoteUpdates.append(ItemNoteUpdate(
                                    itemID: existing.id,
                                    stageTitle: existingStage.title,
                                    itemTitle: existing.title,
                                    note: note
                                ))
                            }
                            continue
                        }
                        if plan.itemAdds.contains(where: { $0.stageID == existingStage.id && TitleMatch.normalize($0.title) == TitleMatch.normalize(itemTitle) }) { continue }
                        plan.itemAdds.append(ImportItemAdd(stageID: existingStage.id, stageTitle: existingStage.title, title: itemTitle, note: cleanNote(item.note)))
                    }
                } else if let pendingIdx = plan.stageAdds.firstIndex(where: { TitleMatch.normalize($0.title) == TitleMatch.normalize(stageTitle) }) {
                    for item in st.items ?? [] {
                        let itemTitle = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !itemTitle.isEmpty else { continue }
                        if plan.stageAdds[pendingIdx].items.contains(where: { TitleMatch.normalize($0.title) == TitleMatch.normalize(itemTitle) }) { continue }
                        plan.stageAdds[pendingIdx].items.append(ImportItemDraft(title: itemTitle, done: item.done ?? false, note: cleanNote(item.note)))
                    }
                } else {
                    var items: [ImportItemDraft] = []
                    for item in st.items ?? [] {
                        let itemTitle = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !itemTitle.isEmpty else { continue }
                        if items.contains(where: { TitleMatch.normalize($0.title) == TitleMatch.normalize(itemTitle) }) { continue }
                        items.append(ImportItemDraft(title: itemTitle, done: item.done ?? false, note: cleanNote(item.note)))
                    }
                    plan.stageAdds.append(ImportStageDraft(title: stageTitle, items: items))
                }
            }
        }

        plan.summaryLines = summaryLines(for: plan, roadmapBefore: roadmap)
        return plan
    }

    static func summaryLines(for plan: ImportPlan, roadmapBefore: Roadmap?) -> [String] {
        var lines: [String] = []
        if !plan.goalAdds.isEmpty {
            lines.append("新增目标：\(plan.goalAdds.map(\.title).joined(separator: "、"))")
        }
        if !plan.goalDeadlineUpdates.isEmpty {
            let parts = plan.goalDeadlineUpdates.map { u in "\(u.title) → \(u.deadline.map(formatDay) ?? "无")" }
            lines.append("更新目标截止日期：\(parts.joined(separator: "；"))")
        }
        if let t = plan.roadmapTitleChange {
            lines.append(roadmapBefore == nil ? "创建路线图：\(t)" : "路线图改名为：\(t)")
        }
        if !plan.stageAdds.isEmpty {
            lines.append("新增阶段：\(plan.stageAdds.map { "「\($0.title)」（\($0.items.count) 条）" }.joined(separator: "、"))")
        }
        if !plan.itemAdds.isEmpty {
            let grouped = Dictionary(grouping: plan.itemAdds, by: \.stageTitle)
                .map { "「\($0.key)」+\($0.value.count) 条：\($0.value.map(\.title).joined(separator: "、"))" }
                .sorted()
            lines.append("新增条目：\(grouped.joined(separator: "；"))")
        }
        if !plan.itemNoteUpdates.isEmpty {
            lines.append("更新条目备注：\(plan.itemNoteUpdates.map(\.itemTitle).joined(separator: "、"))")
        }
        if lines.isEmpty { lines.append("没有需要导入的变化") }
        return lines
    }
}
