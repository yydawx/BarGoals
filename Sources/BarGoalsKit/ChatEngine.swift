import Foundation

public enum ChatPromptBuilder {
    public static let system = """
    你是学习与进展分析助手。用户刚拿到一份 AI 巡检报告，现在要基于报告继续对话（补充解释自己的情况、提问或商量调整）。请结合报告与上下文，用简洁自然的中文回复；不要输出 JSON，不要重复整份报告。引用路线图条目或目标时，请写明所属阶段或条目标题，方便用户在 App 内对照查看。
    """

    public static func user(
        report: InspectionReport,
        goals: [Goal],
        roadmap: Roadmap?,
        history: [ChatMessage]
    ) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        var out = "## 巡检报告（\(df.string(from: report.createdAt))）\n"
        out += "- 总结：\(report.summary)\n"
        out += "- 学习量：\(report.grade) — \(report.learningComment)\n"
        out += "- 统计：提交 \(report.metrics.commits) · 活跃 \(report.metrics.activeDays) 天 · +\(report.metrics.additions) −\(report.metrics.deletions) 行 · 文件 \(report.metrics.filesChanged) 个\n"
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
            out += "- 建议把目标「\(s.goalTitle)」进度调到 \(Int((s.suggestedProgress * 100).rounded()))%：\(s.reason)\n"
        }
        for s in report.roadmapSuggestions {
            out += "- 建议把路线图条目「\(s.stageTitle) › \(s.itemTitle)」标记为\(s.suggestedDone ? "已完成" : "未完成")：\(s.reason)\n"
        }
        out += "\n"

        out += "## 现有目标（标题 | 截止日期 | 当前进度）\n"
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
                    out += "  - [\(item.isDone ? "x" : " ")] \(item.title)\n"
                    if let note = item.note, !note.isEmpty {
                        out += "      备注：\(note.replacingOccurrences(of: "\n", with: " "))\n"
                    }
                }
            }
            out += "\n"
        }

        out += "## 对话记录\n"
        for message in history {
            let who = message.role == "user" ? "用户" : "助手"
            out += "\(who)：\(message.content)\(message.imageFile != nil ? "（附了一张图片）" : "")\n\n"
        }
        out += "请针对最后一条用户消息作答。"
        return out
    }
}
