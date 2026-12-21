import SwiftUI

public struct ReportView: View {
    @ObservedObject var store: Store
    @ObservedObject var coordinator: InspectionCoordinator

    public init(store: Store, coordinator: InspectionCoordinator) {
        self.store = store
        self.coordinator = coordinator
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let error = coordinator.lastError, !error.isEmpty {
                        Text(error)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.red)
                    }
                    if let report = coordinator.latestReport {
                        reportBody(report)
                    } else {
                        Text("还没有巡检记录。配置好 GitHub 仓库与 DeepSeek API Key 后，点下方「立即巡检」生成第一份报告，或等到每日巡检时间自动运行。")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            bottomBar
        }
        .frame(minWidth: 460, minHeight: 460)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("AI 巡检报告")
                .font(.system(size: 15, weight: .semibold))
            if let report = coordinator.latestReport {
                Text(Self.dateFormatter.string(from: report.createdAt))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
    }

    private func reportBody(_ report: InspectionReport) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(report.summary)
                .font(.system(size: 14, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)

            // 客观统计
            quickStat("提交 \(report.metrics.commits)")
            + Text("  ·  ")
            + quickStat("活跃 \(report.metrics.activeDays) 天")
            + Text("  ·  ")
            + quickStat("+\(report.metrics.additions) −\(report.metrics.deletions) 行")
            + Text("  ·  ")
            + quickStat("变更 \(report.metrics.filesChanged) 个文件")
            if !report.metrics.topPaths.isEmpty {
                Text("主要改动：" + report.metrics.topPaths.joined(separator: "；"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            if report.metrics.firstRun {
                Text("首次巡检（回看窗口），之后只统计增量。")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }

            // 学习量
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("学习量评价")
                        .font(.system(size: 12, weight: .semibold))
                    Text(report.grade)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Self.gradeColor(report.grade))
                }
                if !report.learningComment.isEmpty {
                    Text(report.learningComment)
                        .font(.system(size: 12.5))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))

            if !report.findings.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("观察与建议")
                        .font(.system(size: 12, weight: .semibold))
                    ForEach(Array(report.findings.enumerated()), id: \.offset) { _, item in
                        Text("· " + item)
                            .font(.system(size: 12.5))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if !report.goalSuggestions.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("目标进度建议")
                        .font(.system(size: 12, weight: .semibold))
                    ForEach(report.goalSuggestions) { s in
                        goalSuggestionRow(s, report: report)
                    }
                }
            }

            if !report.roadmapSuggestions.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("路线图建议")
                        .font(.system(size: 12, weight: .semibold))
                    ForEach(report.roadmapSuggestions) { s in
                        roadmapSuggestionRow(s, report: report)
                    }
                }
            }
        }
    }

    private func quickStat(_ text: String) -> Text {
        Text(text).font(.system(size: 12, weight: .medium))
    }

    private func goalSuggestionRow(_ s: GoalSuggestion, report: InspectionReport) -> some View {
        let current = store.goals.first(where: { $0.id == s.goalID })?.progress
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(s.goalTitle)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                Spacer()
                suggestionControls(report: report, suggestionID: s.id, apply: {
                    coordinator.applyGoalSuggestion(s, in: report)
                })
            }
            let cur = current.map { "（当前 \(Int(($0 * 100).rounded()))%）" } ?? ""
            Text("建议进度 \(Int((s.suggestedProgress * 100).rounded()))%\(cur)")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            if !s.reason.isEmpty {
                Text(s.reason)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
    }

    private func roadmapSuggestionRow(_ s: RoadmapSuggestion, report: InspectionReport) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("\(s.stageTitle) › \(s.itemTitle)")
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                Spacer()
                suggestionControls(report: report, suggestionID: s.id, apply: {
                    coordinator.applyRoadmapSuggestion(s, in: report)
                })
            }
            Text(s.suggestedDone ? "建议标记为已完成" : "建议标记为未完成")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            if !s.reason.isEmpty {
                Text(s.reason)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
    }

    @ViewBuilder
    private func suggestionControls(report: InspectionReport, suggestionID: UUID, apply: @escaping () -> Void) -> some View {
        switch report.state(of: suggestionID) {
        case .pending:
            HStack(spacing: 6) {
                Button("忽略") {
                    coordinator.ignoreSuggestion(suggestionID, reportID: report.id)
                }
                .controlSize(.small)
                Button("应用") { apply() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        case .applied:
            Text("已应用")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.green)
        case .ignored:
            Text("已忽略")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 8) {
            Button("立即巡检") {
                Task { await coordinator.runInspectionNow() }
            }
            .disabled(coordinator.isInspecting)
            if coordinator.isInspecting {
                ProgressView().controlSize(.small)
                Text("巡检中…")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text("每日 \(String(format: "%02d:%02d", coordinator.config.inspectHour, coordinator.config.inspectMinute)) 自动巡检")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
    }

    private static func gradeColor(_ grade: String) -> Color {
        switch grade.first {
        case "A": return Color.green
        case "B": return Color.blue
        case "C": return Color.orange
        case "D": return Color.red
        default: return Color.secondary
        }
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 HH:mm"
        return f
    }()
}
