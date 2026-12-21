import SwiftUI
import AppKit

public struct ContentView: View {
    @ObservedObject var store: Store
    @ObservedObject var coordinator: InspectionCoordinator

    @State private var newTodoTitle = ""
    @State private var showGoalForm = false
    @State private var newGoalTitle = ""
    @State private var newGoalHasDeadline = false
    @State private var newGoalDeadline = Date().addingTimeInterval(7 * 24 * 3600)
    @FocusState private var todoFieldFocused: Bool
    @Environment(\.openWindow) private var openWindow
    @State private var expandedStages: Set<UUID> = []

    public init(store: Store, coordinator: InspectionCoordinator) {
        self.store = store
        self.coordinator = coordinator
    }

    public var body: some View {
        let groups = store.todoGroups()
        let goals = store.sortedGoals()
        let roadmap = store.roadmap
        let report = coordinator.latestReport
        let error = coordinator.lastError
        let hasError = !(error ?? "").isEmpty
        let scrollHeight = scrollContentHeight(
            groups: groups,
            goals: goals,
            roadmap: roadmap,
            hasReport: report != nil,
            hasError: hasError
        )

        VStack(spacing: 0) {
            header(groups)
                .frame(height: LayoutMetrics.headerHeight)
            Divider()
            ScrollView(.vertical, showsIndicators: scrollHeight > LayoutMetrics.maxScrollHeight) {
                VStack(alignment: .leading, spacing: 0) {
                    todoSection(groups)
                    Divider()
                        .padding(.top, 12)
                        .padding(.horizontal, LayoutMetrics.hPad)
                    goalSection(goals)
                        .padding(.top, 12)
                    Divider()
                        .padding(.top, 12)
                        .padding(.horizontal, LayoutMetrics.hPad)
                    roadmapSection(roadmap)
                        .padding(.top, 12)
                    Divider()
                        .padding(.top, 12)
                        .padding(.horizontal, LayoutMetrics.hPad)
                    inspectionSection(report: report, error: error)
                        .padding(.top, 12)
                    Color.clear.frame(height: 12)
                }
            }
            .frame(height: min(scrollHeight, LayoutMetrics.maxScrollHeight))
            Divider()
            footer
                .frame(height: LayoutMetrics.footerHeight)
        }
        .frame(width: LayoutMetrics.width)
        .task {
            try? await Task.sleep(for: .milliseconds(120))
            todoFieldFocused = true
        }
    }

    // MARK: - Header

    private func header(_ groups: TodoGroups) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.headerDateFormatter.string(from: Date()))
                    .font(.system(size: 15, weight: .semibold))
                Text(summaryText(groups))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, LayoutMetrics.hPad)
    }

    // MARK: - Todos

    private func todoSection(_ groups: TodoGroups) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            quickAddField
                .padding(.horizontal, LayoutMetrics.hPad)
                .padding(.top, 12)

            if !groups.active.isEmpty {
                VStack(spacing: 0) {
                    ForEach(groups.active) { todo in
                        TodoRow(
                            todo: todo,
                            carryLabel: carryLabel(for: todo),
                            rowHeight: LayoutMetrics.todoRowHeight,
                            onToggle: { store.toggleTodo(id: todo.id) },
                            onDelete: { store.deleteTodo(id: todo.id) }
                        )
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 6)
            }

            if !groups.doneToday.isEmpty {
                Text("已完成 \(groups.doneToday.count)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(height: 18)
                    .padding(.horizontal, LayoutMetrics.hPad)
                    .padding(.top, 10)

                VStack(spacing: 0) {
                    ForEach(groups.doneToday) { todo in
                        TodoRow(
                            todo: todo,
                            carryLabel: nil,
                            rowHeight: LayoutMetrics.doneRowHeight,
                            onToggle: { store.toggleTodo(id: todo.id) },
                            onDelete: { store.deleteTodo(id: todo.id) }
                        )
                    }
                }
                .padding(.horizontal, 8)
            }
        }
    }

    // MARK: - Goals

    private func goalSection(_ goals: [Goal]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("近期目标")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button {
                    showGoalForm.toggle()
                    if !showGoalForm { resetGoalForm() }
                } label: {
                    Image(systemName: showGoalForm ? "xmark" : "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(showGoalForm ? "收起" : "添加目标")
                .accessibilityLabel(showGoalForm ? "收起添加目标表单" : "添加目标")
            }
            .frame(height: 24)
            .padding(.horizontal, LayoutMetrics.hPad)

            if showGoalForm {
                goalForm
                    .padding(.horizontal, LayoutMetrics.hPad)
                    .padding(.top, 8)
            }

            if !goals.isEmpty {
                VStack(spacing: LayoutMetrics.goalCardSpacing) {
                    ForEach(goals) { goal in
                        GoalCard(
                            goal: goal,
                            onProgress: { store.setGoalProgress(id: goal.id, progress: $0) },
                            onDelete: { store.deleteGoal(id: goal.id) }
                        )
                        .frame(height: LayoutMetrics.goalCardHeight)
                    }
                }
                .padding(.horizontal, LayoutMetrics.hPad)
                .padding(.top, 8)
            } else if !showGoalForm {
                Text("还没有目标，点右上角 + 添加")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(height: 22)
                    .padding(.horizontal, LayoutMetrics.hPad)
                    .padding(.top, 4)
            }
        }
    }

    private var quickAddField: some View {
        HStack(spacing: 6) {
            Image(systemName: "plus")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField("添加今天的待办，回车保存", text: $newTodoTitle)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($todoFieldFocused)
                .onSubmit(commitNewTodo)
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
    }

    private var goalForm: some View {
        VStack(spacing: 8) {
            TextField("目标名称，例如：完成比赛报名", text: $newGoalTitle)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13))
                .onSubmit(commitNewGoal)
            HStack(spacing: 8) {
                Toggle("截止日期", isOn: $newGoalHasDeadline)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))
                if newGoalHasDeadline {
                    DatePicker("", selection: $newGoalDeadline, displayedComponents: .date)
                        .labelsHidden()
                        .datePickerStyle(.compact)
                        .controlSize(.small)
                }
                Spacer(minLength: 0)
                Button("取消") {
                    resetGoalForm()
                    showGoalForm = false
                }
                .controlSize(.small)
                Button("添加") {
                    commitNewGoal()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(newGoalTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(10)
        .frame(height: LayoutMetrics.goalFormHeight)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }

    // MARK: - Roadmap

    private func roadmapSection(_ roadmap: Roadmap?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("学习路线")
                    .font(.system(size: 13, weight: .semibold))
                if let roadmap, !roadmap.title.isEmpty {
                    Text(roadmap.title)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 4)
            }
            .frame(height: 24)
            .padding(.horizontal, LayoutMetrics.hPad)

            if let roadmap, !roadmap.stages.isEmpty {
                VStack(spacing: LayoutMetrics.stageSpacing) {
                    ForEach(roadmap.stages) { stage in
                        RoadmapStageRow(
                            stage: stage,
                            expanded: expandedStages.contains(stage.id),
                            onToggleExpand: {
                                if expandedStages.contains(stage.id) {
                                    expandedStages.remove(stage.id)
                                } else {
                                    expandedStages.insert(stage.id)
                                }
                            },
                            onSetItemDone: { id, done in
                                store.setRoadmapItemDone(id: id, done: done)
                            }
                        )
                    }
                }
                .padding(.horizontal, LayoutMetrics.hPad)
                .padding(.top, 8)
            } else {
                Text("还没有学习路线，在设置里从仓库导入")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(height: 22)
                    .padding(.horizontal, LayoutMetrics.hPad)
                    .padding(.top, 4)
            }
        }
    }

    // MARK: - Inspection

    private func inspectionSection(report: InspectionReport?, error: String?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("AI 巡检")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if coordinator.isInspecting {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.7)
                    Text("巡检中…")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                    Button {
                        Task { await coordinator.runInspectionNow() }
                    } label: {
                        Text("立即巡检")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    .help("立即向 DeepSeek 发一次巡检请求")
                }
            }
            .frame(height: 24)
            .padding(.horizontal, LayoutMetrics.hPad)

            if let report {
                Button(action: openReport) {
                    inspectionCard(report)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, LayoutMetrics.hPad)
                .padding(.top, 4)
            } else {
                Text(coordinator.config.isInspectionConfigured ? "还没有巡检记录" : "先在设置里配置 DeepSeek 与笔记仓库")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(height: 22)
                    .padding(.horizontal, LayoutMetrics.hPad)
                    .padding(.top, 4)
            }

            if let error, !error.isEmpty {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.red)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(height: 18)
                    .padding(.horizontal, LayoutMetrics.hPad)
                    .padding(.top, 4)
            }
        }
    }

    private func inspectionCard(_ report: InspectionReport) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(Self.reportDateFormatter.string(from: report.createdAt) + " 巡检")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                Text("学习量 \(report.grade)")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Self.gradeColor(report.grade))
                Spacer(minLength: 4)
                if report.pendingCount > 0 {
                    Text("\(report.pendingCount) 条建议待确认")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .frame(height: 14)
            Text(report.summary)
                .font(.system(size: 12))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(height: LayoutMetrics.inspectionCardHeight)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
        .contentShape(Rectangle())
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 10) {
            Text("BarGoals")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            Spacer()
            SettingsLink {
                Image(systemName: "gearshape")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("设置")
            .accessibilityLabel("设置")
            Menu {
                Button("在访达中显示数据文件") {
                    NSWorkspace.shared.activateFileViewerSelecting([store.fileURL])
                }
                Divider()
                Button("退出 BarGoals") {
                    NSApp.terminate(nil)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("更多操作")
        }
        .padding(.horizontal, LayoutMetrics.hPad)
    }

    // MARK: - Actions

    private func openReport() {
        openWindow(id: "report")
        NSApp.activate(ignoringOtherApps: true)
    }

    private func commitNewTodo() {
        let trimmed = newTodoTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.addTodo(title: trimmed)
        newTodoTitle = ""
        todoFieldFocused = true
    }

    private func commitNewGoal() {
        let trimmed = newGoalTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.addGoal(title: trimmed, deadline: newGoalHasDeadline ? newGoalDeadline : nil)
        resetGoalForm()
        showGoalForm = false
    }

    private func resetGoalForm() {
        newGoalTitle = ""
        newGoalHasDeadline = false
        newGoalDeadline = Date().addingTimeInterval(7 * 24 * 3600)
    }

    // MARK: - Helpers

    private func summaryText(_ groups: TodoGroups) -> String {
        if groups.active.isEmpty {
            return groups.doneToday.isEmpty ? "今天还没有待办" : "今天的待办全部完成"
        }
        if groups.doneToday.isEmpty {
            return "还有 \(groups.active.count) 项待办"
        }
        return "还有 \(groups.active.count) 项待办 · 已完成 \(groups.doneToday.count) 项"
    }

    private func carryLabel(for todo: Todo) -> String? {
        let calendar = Calendar.current
        guard !calendar.isDateInToday(todo.createdAt) else { return nil }
        if calendar.isDateInYesterday(todo.createdAt) { return "昨天" }
        return Self.shortDateFormatter.string(from: todo.createdAt)
    }

    /// 与各视图内写死的 padding / 行高保持一致。
    private func scrollContentHeight(
        groups: TodoGroups,
        goals: [Goal],
        roadmap: Roadmap?,
        hasReport: Bool,
        hasError: Bool
    ) -> CGFloat {
        var height: CGFloat = 12 + 30
        if !groups.active.isEmpty {
            height += 6 + CGFloat(groups.active.count) * LayoutMetrics.todoRowHeight
        }
        if !groups.doneToday.isEmpty {
            height += 10 + 18 + CGFloat(groups.doneToday.count) * LayoutMetrics.doneRowHeight
        }
        // divider + 目标区
        height += 12 + 1
        height += 12 + 24
        if showGoalForm {
            height += 8 + LayoutMetrics.goalFormHeight
        }
        if !goals.isEmpty {
            height += 8
                + CGFloat(goals.count) * LayoutMetrics.goalCardHeight
                + CGFloat(max(goals.count - 1, 0)) * LayoutMetrics.goalCardSpacing
        } else if !showGoalForm {
            height += 4 + 22
        }
        // divider + 路线图区
        height += 12 + 1
        height += 12 + 24
        if let roadmap, !roadmap.stages.isEmpty {
            height += 8
            for (index, stage) in roadmap.stages.enumerated() {
                if index > 0 { height += LayoutMetrics.stageSpacing }
                height += LayoutMetrics.stageRowHeight
                if expandedStages.contains(stage.id) {
                    height += CGFloat(stage.items.count) * LayoutMetrics.stageItemRowHeight
                }
            }
        } else {
            height += 4 + 22
        }
        // divider + 巡检区
        height += 12 + 1
        height += 12 + 24
        if hasReport {
            height += 4 + LayoutMetrics.inspectionCardHeight
        } else {
            height += 4 + 22
        }
        if hasError {
            height += 4 + 18
        }
        // 底部留白
        height += 12
        return height + 2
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

    private static let headerDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 EEEE"
        return formatter
    }()

    private static let shortDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "M/d"
        return formatter
    }()

    private static let reportDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter
    }()
}
