import Foundation

public struct AssistantAction: Codable, Equatable, Identifiable {
    public var id: UUID
    public var kind: String
    public var goal: String?
    public var progress: Double?
    public var deadline: String?
    public var stage: String?
    public var item: String?
    public var note: String?
    public var done: Bool?
    public var title: String?
    public var applied: Bool?
    public var ignored: Bool?

    public init(
        id: UUID = UUID(),
        kind: String,
        goal: String? = nil,
        progress: Double? = nil,
        deadline: String? = nil,
        stage: String? = nil,
        item: String? = nil,
        note: String? = nil,
        done: Bool? = nil,
        title: String? = nil,
        applied: Bool? = nil,
        ignored: Bool? = nil
    ) {
        self.id = id
        self.kind = kind
        self.goal = goal
        self.progress = progress
        self.deadline = deadline
        self.stage = stage
        self.item = item
        self.note = note
        self.done = done
        self.title = title
        self.applied = applied
        self.ignored = ignored
    }
}

public extension AssistantAction {
    var summaryText: String {
        switch kind {
        case "set_goal_progress":
            let pct = Int(((progress ?? 0) * 100).rounded())
            return "目标「\(goal ?? "?")」进度 → \(pct)%"
        case "set_goal_deadline":
            return "目标「\(goal ?? "?")」截止 → \(deadline ?? "无")"
        case "add_goal":
            let dl = deadline.map { "，截止 \($0)" } ?? ""
            return "新增目标「\(title ?? goal ?? "?")」\(dl)"
        case "delete_goal":
            return "删除目标「\(goal ?? "?")」"
        case "set_item_done":
            return "\(done == true ? "勾选" : "取消勾选")「\(stage ?? "?") › \(item ?? "?")」"
        case "set_item_note":
            let text = note ?? ""
            return "更新「\(stage ?? "?") › \(item ?? "?")」备注：\(text.prefix(40))\(text.count > 40 ? "…" : "")"
        case "add_item":
            return "在「\(stage ?? "?")」新增条目「\(item ?? "?")」"
        case "delete_item":
            return "删除条目「\(stage ?? "?") › \(item ?? "?")」"
        default:
            return kind
        }
    }
}

public struct AssistantMessage: Codable, Equatable, Identifiable {
    public var id: UUID
    public var role: String
    public var content: String
    public var imageFile: String?
    public var actions: [AssistantAction]?
    public var profileUpdated: Bool?
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        role: String,
        content: String,
        imageFile: String? = nil,
        actions: [AssistantAction]? = nil,
        profileUpdated: Bool? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.imageFile = imageFile
        self.actions = actions
        self.profileUpdated = profileUpdated
        self.createdAt = createdAt
    }
}

public extension AssistantMessage {
    /// 本轮对话中尚未处理的建议（已应用或已忽略的不算）。
    var pendingActions: [AssistantAction] {
        (actions ?? []).filter { $0.applied != true && $0.ignored != true }
    }
}

public struct ParsedAssistantReply: Equatable {
    public var reply: String
    public var actions: [AssistantAction]
    public var profile: String?
}

public enum AssistantPromptBuilder {
    public static let system = """
    你是 BarGoals 的 AI 助手。用户会和你讨论他的目标、学习路线与今日待办，你也可以帮他把修改落到 App 里。
    只输出一个 JSON 对象：{"reply":"给你的回复（简洁自然的中文）","actions":[...]}。
    actions 只在用户明确要修改时才给出（没有就输出空数组）；用户只想聊天或询问时不要给 action。
    所有 goal / stage / item 必须原样使用下面上下文中的标题；不确定或指代不明就先提问、不要猜测着改。
    区分两种语气：当用户在和你商量、征求看法时，给出你认为合理的建议（可以提出不同意见、指出风险或更优方案）；当用户明确下达命令或要求执行时，应当听从并照做，不要推辞、不要反复劝说。

    你还在维护一份《用户档案》：Markdown 文本，记录与用户目标/学习相关的长期个人信息（身份背景、时间安排与约束、习惯与偏好、常用设备/环境、近期重要事件等）。如果本轮对话透露了值得长期记住的新信息或对已有信息的更正，请在 JSON 中额外返回 "profile" 字段——更新后的完整档案（简洁，不超过 1500 字，只保留与目标/学习相关的稳定信息，不记临时琐事）；没有变化就省略该字段。
    """

    public static func user(goals: [Goal], roadmap: Roadmap?, todos: [Todo], profile: String = "", reports: [InspectionReport] = [], history: [AssistantMessage]) -> String {
        var out = "## 当前目标（标题 | 截止日期 | 进度）\n"
        if goals.isEmpty {
            out += "（无）\n"
        } else {
            let day = DateFormatter()
            day.dateFormat = "yyyy-MM-dd"
            for g in goals {
                let deadline = g.deadline.map { day.string(from: $0) } ?? "无"
                out += "- \(g.title) | \(deadline) | \(Int((g.progress * 100).rounded()))%\n"
            }
        }
        out += "\n"

        if let roadmap, !roadmap.stages.isEmpty {
            out += "## 学习路线：\(roadmap.title)\n"
            for stage in roadmap.stages {
                out += "- 阶段「\(stage.title)」\n"
                for item in stage.items {
                    out += "  - [\(item.isDone ? "x" : " ")] \(item.title)"
                    if let note = item.note, !note.isEmpty {
                        out += "（备注：\(note.replacingOccurrences(of: "\n", with: " "))）"
                    }
                    out += "\n"
                }
            }
            out += "\n"
        }

        if !todos.isEmpty {
            out += "## 今天还没完成的待办\n"
            for t in todos.prefix(20) {
                out += "- \(t.title)\n"
            }
            out += "\n"
        }

        if !reports.isEmpty {
            out += ReportHistoryFormatter.section(reports: reports, limit: 10, title: "最近巡检记录（新→旧，含巡检时间）")
            out += "\n"
        }

        out += "## 用户档案（由你维护，与用户目标相关的长期信息）\n"
        let trimmedProfile = profile.trimmingCharacters(in: .whitespacesAndNewlines)
        out += trimmedProfile.isEmpty ? "（空）\n" : trimmedProfile + "\n"
        out += "\n"

        out += "## 对话记录\n"
        for message in history {
            if message.role == "user" {
                out += "用户：\(message.content)\(message.imageFile != nil ? "（附了一张图片）" : "")\n\n"
            } else {
                out += "助手：\(message.content)\n"
                if let actions = message.actions, !actions.isEmpty {
                    let labels = actions.map { "\($0.kind)\($0.applied == true ? "(已应用)" : "")" }
                    out += "（本轮操作：\(labels.joined(separator: ", "))）\n"
                }
                out += "\n"
            }
        }
        out += "请针对最后一条用户消息回复。\n"
        out += "输出格式：{\"reply\":\"...\",\"actions\":[...],\"profile\":\"可选：更新后的完整用户档案 Markdown（仅在需要更新时给出）\"}\n"
        out += actionInstructions
        return out
    }

    public static let actionInstructions = """
    actions 支持的 type 与字段：
    - set_goal_progress: {"type":"set_goal_progress","goal":"...","progress":0.7}（progress 为 0-1 小数）
    - set_goal_deadline: {"type":"set_goal_deadline","goal":"...","deadline":"YYYY-MM-DD" 或 null（清空）}
    - add_goal: {"type":"add_goal","title":"...","deadline":null}
    - delete_goal: {"type":"delete_goal","goal":"..."}
    - set_item_done: {"type":"set_item_done","stage":"...","item":"...","done":true}
    - set_item_note: {"type":"set_item_note","stage":"...","item":"...","note":"完整的备注/验收标准文本"}
    - add_item: {"type":"add_item","stage":"...","item":"...","note":"可选"}
    - delete_item: {"type":"delete_item","stage":"...","item":"..."}
    输出格式示例：{"reply":"好的，我把进度改成 70% 了。","actions":[{"type":"set_goal_progress","goal":"完成 K230 板卡 PR","progress":0.7}]}
    """
}

public enum AssistantParser {
    private static func stringValue(_ any: Any?) -> String? {
        switch any {
        case let s as String: return s
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            return n.stringValue
        default: return nil
        }
    }

    private static func doubleValue(_ any: Any?) -> Double? {
        switch any {
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            return n.doubleValue
        case let s as String:
            return Double(s.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "%", with: ""))
        default: return nil
        }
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
        default: return nil
        }
    }

    private static func clean(_ any: Any?) -> String? {
        guard let s = stringValue(any)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        return s
    }

    private static let kindAliases: [String: String] = [
        "update_goal_progress": "set_goal_progress",
        "set_progress": "set_goal_progress",
        "update_progress": "set_goal_progress",
        "update_goal_deadline": "set_goal_deadline",
        "update_deadline": "set_goal_deadline",
        "create_goal": "add_goal",
        "new_goal": "add_goal",
        "remove_goal": "delete_goal",
        "toggle_item": "set_item_done",
        "mark_item_done": "set_item_done",
        "update_item_note": "set_item_note",
        "set_note": "set_item_note",
        "create_item": "add_item",
        "new_item": "add_item",
        "remove_item": "delete_item",
    ]

    public static func parse(_ text: String) throws -> ParsedAssistantReply {
        let cleaned = ReportParser.stripFences(text)
        guard let data = cleaned.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data),
              let root = obj as? [String: Any] else {
            throw InspectorError.invalidJSON(String(cleaned.prefix(200)))
        }

        let reply = (clean(root["reply"]) ?? clean(root["message"]) ?? clean(root["content"]) ?? "")
        var actions: [AssistantAction] = []
        let rawActions: [Any] = (root["actions"] as? [Any] ?? [])
            + (root["changes"] as? [Any] ?? [])
            + (root["operations"] as? [Any] ?? [])
        for case let dict as [String: Any] in rawActions {
            let rawKind = (clean(dict["type"]) ?? clean(dict["action"]) ?? clean(dict["kind"]) ?? clean(dict["op"]) ?? "").lowercased()
            let kind = kindAliases[rawKind] ?? rawKind
            let goal = clean(dict["goal"]) ?? clean(dict["goal_title"]) ?? clean(dict["goalTitle"])
            let stage = clean(dict["stage"]) ?? clean(dict["stage_title"]) ?? clean(dict["stageTitle"])
            let item = clean(dict["item"]) ?? clean(dict["item_title"]) ?? clean(dict["itemTitle"])
            let title = clean(dict["title"]) ?? clean(dict["new_title"])

            var action: AssistantAction?
            switch kind {
            case "set_goal_progress":
                if goal != nil, var progress = doubleValue(dict["progress"]) ?? doubleValue(dict["suggested_progress"]) {
                    if progress > 1.0 {
                        progress = progress <= 2.0 ? 1.0 : progress / 100.0
                    }
                    action = AssistantAction(kind: kind, goal: goal, progress: (min(max(progress, 0), 1) * 20).rounded() / 20)
                }
            case "set_goal_deadline":
                if goal != nil {
                    let rawDeadline = clean(dict["deadline"])
                    action = AssistantAction(kind: kind, goal: goal, deadline: rawDeadline?.lowercased() == "null" ? nil : rawDeadline)
                }
            case "add_goal":
                if let t = title ?? goal {
                    action = AssistantAction(kind: kind, goal: nil, deadline: clean(dict["deadline"]), title: t)
                }
            case "delete_goal":
                if goal != nil { action = AssistantAction(kind: kind, goal: goal) }
            case "set_item_done":
                if let s = stage, let it = item {
                    action = AssistantAction(kind: kind, stage: s, item: it, done: boolValue(dict["done"]) ?? true)
                }
            case "set_item_note":
                if let s = stage, let it = item, let note = clean(dict["note"]) ?? clean(dict["acceptance"]) {
                    action = AssistantAction(kind: kind, stage: s, item: it, note: note)
                }
            case "add_item":
                if let s = stage, let it = item ?? title {
                    action = AssistantAction(kind: kind, stage: s, item: it, note: clean(dict["note"]))
                }
            case "delete_item":
                if let s = stage, let it = item { action = AssistantAction(kind: kind, stage: s, item: it) }
            default:
                break
            }
            if let action { actions.append(action) }
        }

        if reply.isEmpty && actions.isEmpty {
            throw InspectorError.invalidJSON(String(cleaned.prefix(200)))
        }
        let profile = clean(root["profile"]) ?? clean(root["user_profile"]) ?? clean(root["profile_update"])
        return ParsedAssistantReply(
            reply: reply.isEmpty ? "（已生成操作建议，请查看下方）" : reply,
            actions: actions,
            profile: profile
        )
    }
}
