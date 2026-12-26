import Foundation

public enum ChatPromptBuilder {
    public static let system = """
    你是学习与进展分析助手。用户刚拿到一份 AI 巡检报告，现在要基于报告继续对话（补充解释自己的情况、提问，或要求修改目标/路线图）。
    请结合报告与上下文，用简洁自然的中文回复；不要重复整份报告。只输出一个 JSON 对象：{"reply":"给你的回复","actions":[...]}。
    actions 只在用户明确要修改时才给出（没有就输出空数组）；所有 goal / stage / item 必须原样使用上下文中的标题；引用条目时写明所属阶段或条目标题，方便用户在 App 内对照查看；不确定就先提问、不要猜测着改。
    区分两种语气：当用户在和你商量、征求看法时，给出你认为合理的建议（可以提出不同意见、指出风险或更优方案）；当用户明确下达命令或要求执行时，应当听从并照做，不要推辞、不要反复劝说。
    """

    public static func user(
        report: InspectionReport,
        goals: [Goal],
        roadmap: Roadmap?,
        history: [ChatMessage],
        recentReports: [InspectionReport] = []
    ) -> String {
        let df = Self.makeFormatter("yyyy-MM-dd HH:mm")
        let dayFormatter = Self.makeFormatter("yyyy-MM-dd")
        var out = "## 巡检报告（\(df.string(from: report.createdAt))）\n"
        out += "- 总结：\(report.summary)\n"
        out += "- 学习量：\(report.grade) — \(report.learningComment)\n"
        out += "- 统计：提交 \(report.metrics.commits) · 活跃 \(report.metrics.activeDays) 天 · +\(report.metrics.additions) −\(report.metrics.deletions) 行 · 文件 \(report.metrics.filesChanged) 个\n"
        if let note = report.sourceNote, !note.isEmpty {
            out += "- 统计口径说明：\(note)\n"
        }
        if !report.metrics.topPaths.isEmpty {
            out += "- 主要改动：\(report.metrics.topPaths.joined(separator: "；"))\n"
        }
        if !report.findings.isEmpty {
            out += "- 观察：\n"
            for f in report.findings {
                out += "  - \(f)\n"
            }
        }
        for s in report.goalSuggestions {
            out += "- 建议把目标「\(s.goalTitle)」进度调到 \(PromptText.percent(s.suggestedProgress))：\(s.reason)\n"
        }
        for s in report.roadmapSuggestions {
            out += "- 建议把路线图条目「\(s.stageTitle) › \(s.itemTitle)」标记为\(s.suggestedDone ? "已完成" : "未完成")：\(s.reason)\n"
        }
        out += "\n"
        let otherReports = recentReports.filter { $0.id != report.id }
        if !otherReports.isEmpty {
            out += ReportHistoryFormatter.section(reports: otherReports, limit: 9, title: "更早的巡检记录（新→旧，含巡检时间）")
            out += "\n"
        }

        out += "## 现有目标（标题 | 截止日期 | 当前进度）\n"
        if goals.isEmpty {
            out += "（无）\n"
        } else {
            for g in goals {
                let deadline = g.deadline.map { dayFormatter.string(from: $0) } ?? "无"
                out += "- \(g.title) | \(deadline) | \(PromptText.percent(g.progress))\n"
            }
        }
        out += "\n"

        if let roadmap, !roadmap.stages.isEmpty {
            out += "## 学习路线：\(roadmap.title)\n"
            for stage in roadmap.stages {
                out += "- 阶段「\(stage.title)」\n"
                for item in stage.items {
                    out += "  - [\(item.isDone ? "x" : " ")] \(item.title)\n"
                    if let note = item.note, !note.isEmpty {
                        out += "      备注：\(note.replacingOccurrences(of: "\n", with: " "))\n"
                    }
                }
            }
            out += "\n"
        }

        out += "## 对话记录\n"
        out += PromptText.historyLines(
            rolesAndContent: history.map { ($0.role, $0.content, $0.imageFile != nil) },
            actionsSummary: { index in
                guard let actions = history[index].actions else { return nil }
                return PromptText.labels(for: actions, prefix: "本轮建议")
            }
        )
        out += "请针对最后一条用户消息作答；如需修改目标或路线图，把操作放进 actions，否则 actions 为空数组。\n"
        out += AssistantPromptBuilder.actionInstructions
        return out
    }

    private static func makeFormatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = format
        return f
    }
}


public enum ReportHistoryFormatter {
    private static let df: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    static func compact(_ report: InspectionReport) -> String {
        var out = "### 巡检 \(df.string(from: report.createdAt)) · 学习量 \(report.grade)\n"
        out += "- 总结：\(report.summary)\n"
        if !report.learningComment.isEmpty {
            out += "- 评语：\(report.learningComment)\n"
        }
        out += "- 统计：提交 \(report.metrics.commits) · 活跃 \(report.metrics.activeDays) 天 · +\(report.metrics.additions) −\(report.metrics.deletions) 行 · 文件 \(report.metrics.filesChanged) 个\n"
        if let note = report.sourceNote, !note.isEmpty {
            out += "- 统计口径说明：\(note)\n"
        }
        if !report.findings.isEmpty {
            out += "- 观察：" + report.findings.joined(separator: "；") + "\n"
        }
        return out
    }

    public static func section(reports: [InspectionReport], limit: Int = 10, title: String) -> String {
        let slice = reports.prefix(max(0, limit))
        guard !slice.isEmpty else { return "" }
        var out = "## \(title)\n"
        for report in slice {
            out += compact(report) + "\n"
        }
        return out
    }
}
