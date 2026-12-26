import Foundation

public struct AssistantAction: Codable, Equatable, Identifiable, Sendable {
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
    public var goalID: UUID?
    public var itemID: UUID?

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
        ignored: Bool? = nil,
        goalID: UUID? = nil,
        itemID: UUID? = nil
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
        self.goalID = goalID
        self.itemID = itemID
    }
}

public extension AssistantAction {
    var summaryText: String {
        switch kind {
        case "set_goal_progress":
            let pct = (progress ?? 0).isFinite ? "\(Int(((progress ?? 0) * 100).rounded()))%" : "?"
            return "目标「\(goal ?? "?")」进度 → \(pct)"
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
            if text.isEmpty { return "清空「\(stage ?? "?") › \(item ?? "?")」备注" }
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

public struct AssistantMessage: Codable, Equatable, Identifiable, Sendable {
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
    public var droppedCount: Int = 0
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
            let day = Self.dayFormatter()
            for g in goals {
                let deadline = g.deadline.map { day.string(from: $0) } ?? "无"
                out += "- \(g.title) | \(deadline) | \(PromptText.percent(g.progress))\n"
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
            out += "## 当前未完成待办（含顺延，最多 20 条）\n"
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
        let boundedProfile = String(trimmedProfile.prefix(4000))
        out += boundedProfile.isEmpty ? "（空）\n" : boundedProfile + (trimmedProfile.count > 4000 ? "\n（档案过长已截断）" : "") + "\n"
        out += "\n"

        out += "## 对话记录\n"
        out += PromptText.historyLines(
            rolesAndContent: history.map { ($0.role, $0.content, $0.imageFile != nil) },
            actionsSummary: { index in
                guard let actions = history[index].actions else { return nil }
                return PromptText.labels(for: actions, prefix: "本轮操作")
            }
        )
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
    - set_item_note: {"type":"set_item_note","stage":"...","item":"...","note":"完整的备注/验收标准文本（传空字符串可清空备注）"}
    - add_item: {"type":"add_item","stage":"...","item":"...","note":"可选"}
    - delete_item: {"type":"delete_item","stage":"...","item":"..."}
    输出格式示例：{"reply":"好的，我把进度改成 70% 了。","actions":[{"type":"set_goal_progress","goal":"完成 K230 板卡 PR","progress":0.7}]}
    """

    static func dayFormatter() -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd"
        return f
    }
}

/// 发给模型的公共文本片段：百分比安全格式化、历史滑动窗口与历史 action 摘要。
enum PromptText {
    static func percent(_ value: Double) -> String {
        guard value.isFinite else { return "?" }
        return "\(Int((value * 100).rounded()))%"
    }

    static func actionStatus(_ action: AssistantAction) -> String {
        action.applied == true ? "(已应用)" : (action.ignored == true ? "(已忽略)" : "(待确认)")
    }

    static func labels(for actions: [AssistantAction], prefix: String) -> String? {
        guard !actions.isEmpty else { return nil }
        let items = actions.map { $0.summaryText + actionStatus($0) }
        return "\(prefix)：" + items.joined(separator: "；")
    }

    /// 只发送最近 window 条历史，避免对话无限增长撑爆上下文；磁盘上的完整记录不受影响。
    static func historyLines(
        rolesAndContent: [(role: String, content: String, hasImage: Bool)],
        window: Int = 20,
        actionsSummary: (Int) -> String?
    ) -> String {
        var out = ""
        let start = max(0, rolesAndContent.count - window)
        if start > 0 {
            out += "（更早的 \(start) 条历史消息已省略）\n\n"
        }
        for index in start..<rolesAndContent.count {
            let item = rolesAndContent[index]
            if item.role == "user" {
                out += "用户：\(item.content)\(item.hasImage ? "（图片附件，历史图片不重发，请勿臆测图中细节）" : "")\n\n"
            } else {
                out += "助手：\(item.content)\n"
                if let summary = actionsSummary(index) {
                    out += "（\(summary)）\n"
                }
                out += "\n"
            }
        }
        return out
    }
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
        let value: Double?
        switch any {
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            value = n.doubleValue
        case let s as String:
            value = Double(s.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "%", with: ""))
        default: value = nil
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

    public static func parse(
        _ text: String,
        goals: [Goal] = [],
        roadmap: Roadmap? = nil
    ) throws -> ParsedAssistantReply {
        let cleaned = ReportParser.stripFences(text)
        guard let data = cleaned.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data),
              let root = obj as? [String: Any] else {
            throw InspectorError.invalidJSON(String(cleaned.prefix(200)))
        }

        let reply = (clean(root["reply"]) ?? clean(root["message"]) ?? clean(root["content"]) ?? "")
        var actions: [AssistantAction] = []
        var droppedCount = 0

        // 只取第一个存在的别名键，避免模型同时给出 actions 与 changes 时重复执行
        var rawActions: [Any] = []
        for key in ["actions", "changes", "operations"] where root.keys.contains(key) {
            if let arr = root[key] as? [Any] {
                rawActions = arr
            } else if let dict = root[key] as? [String: Any] {
                rawActions = [dict]
            }
            break
        }

        for rawItem in rawActions {
            guard let dict = rawItem as? [String: Any] else {
                droppedCount += 1
                continue
            }
            let rawKind = (clean(dict["type"]) ?? clean(dict["action"]) ?? clean(dict["kind"]) ?? clean(dict["op"]) ?? "").lowercased()
            let kind = kindAliases[rawKind] ?? rawKind
            let goal = clean(dict["goal"]) ?? clean(dict["goal_title"]) ?? clean(dict["goalTitle"])
            let stage = clean(dict["stage"]) ?? clean(dict["stage_title"]) ?? clean(dict["stageTitle"])
            let item = clean(dict["item"]) ?? clean(dict["item_title"]) ?? clean(dict["itemTitle"])
            let title = clean(dict["title"]) ?? clean(dict["new_title"])

            var action: AssistantAction?
            switch kind {
            case "set_goal_progress":
                if let g = goal, var progress = doubleValue(dict["progress"]) ?? doubleValue(dict["suggested_progress"]) {
                    if progress > 1.0 {
                        progress = progress <= 2.0 ? 1.0 : progress / 100.0
                    }
                    action = AssistantAction(kind: kind, goal: g, progress: (min(max(progress, 0), 1) * 20).rounded() / 20)
                }
            case "set_goal_deadline":
                // 仅显式给出 null / "null" 才表示清空；省略 deadline 或非法字符串都不当作清空
                if let g = goal, dict.keys.contains("deadline") {
                    let rawDeadline = clean(dict["deadline"])
                    action = AssistantAction(kind: kind, goal: g, deadline: rawDeadline?.lowercased() == "null" ? nil : rawDeadline)
                }
            case "add_goal":
                if let t = title ?? goal {
                    let rawDL = clean(dict["deadline"])
                    let dl = rawDL?.lowercased() == "null" ? nil : rawDL
                    action = AssistantAction(kind: kind, goal: nil, deadline: dl, title: t)
                }
            case "delete_goal":
                if let g = goal { action = AssistantAction(kind: kind, goal: g) }
            case "set_item_done":
                if let s = stage, let it = item, let d = boolValue(dict["done"]) {
                    action = AssistantAction(kind: kind, stage: s, item: it, done: d)
                }
            case "set_item_note":
                if let s = stage, let it = item, dict.keys.contains("note") || dict.keys.contains("acceptance") {
                    let noteAny = dict["note"] ?? dict["acceptance"]
                    if noteAny is NSNull {
                        action = AssistantAction(kind: kind, stage: s, item: it, note: "")
                    } else if let noteText = noteString(noteAny) {
                        action = AssistantAction(kind: kind, stage: s, item: it, note: noteText)
                    }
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

            guard var bound = action else {
                droppedCount += 1
                continue
            }
            // 预绑定当前 Store 中的目标/条目 UUID 并回填规范标题，卡片展示真实目标
            switch bound.kind {
            case "set_goal_progress", "set_goal_deadline":
                if let g = bound.goal, let idx = TitleMatch.index(of: g, in: goals.map(\.title)) {
                    bound.goalID = goals[idx].id
                    bound.goal = goals[idx].title
                }
            case "delete_goal":
                if let g = bound.goal, let idx = TitleMatch.exactIndex(of: g, in: goals.map(\.title)) {
                    bound.goalID = goals[idx].id
                    bound.goal = goals[idx].title
                }
            case "add_item":
                if let s = bound.stage, let si = TitleMatch.index(of: s, in: (roadmap?.stages ?? []).map(\.title)) {
                    bound.stage = roadmap?.stages[si].title
                }
            case "set_item_done", "set_item_note":
                bindItem(&bound, roadmap: roadmap, exactOnly: false)
            case "delete_item":
                bindItem(&bound, roadmap: roadmap, exactOnly: true)
            default:
                break
            }
            actions.append(bound)
        }

        if reply.isEmpty && actions.isEmpty {
            throw InspectorError.invalidJSON(String(cleaned.prefix(200)))
        }
        let profile = clean(root["profile"]) ?? clean(root["user_profile"]) ?? clean(root["profile_update"])
        return ParsedAssistantReply(
            reply: reply.isEmpty ? "（已生成操作建议，请查看下方）" : reply,
            actions: actions,
            profile: profile,
            droppedCount: droppedCount
        )
    }

    private static func bindItem(_ action: inout AssistantAction, roadmap: Roadmap?, exactOnly: Bool) {
        guard let roadmap, let s = action.stage, let it = action.item else { return }
        let stageTitles = roadmap.stages.map(\.title)
        let si = exactOnly
            ? TitleMatch.exactIndex(of: s, in: stageTitles)
            : TitleMatch.index(of: s, in: stageTitles)
        guard let si else { return }
        let stage = roadmap.stages[si]
        let itemTitles = stage.items.map(\.title)
        let ii = exactOnly
            ? TitleMatch.exactIndex(of: it, in: itemTitles)
            : TitleMatch.index(of: it, in: itemTitles)
        guard let ii else { return }
        action.itemID = stage.items[ii].id
        action.stage = stage.title
        action.item = stage.items[ii].title
    }

    /// 备注字段允许空字符串（表示清空备注），也兼容字符串数组拼接。
    private static func noteString(_ any: Any?) -> String? {
        if let s = any as? String {
            return s.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let arr = any as? [Any] {
            let parts = arr.compactMap { stringValue($0)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            return parts.isEmpty ? "" : parts.joined(separator: "\n")
        }
        return stringValue(any)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
