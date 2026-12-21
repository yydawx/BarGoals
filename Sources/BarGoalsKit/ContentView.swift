import SwiftUI
import AppKit

public struct ContentView: View {
    @ObservedObject var store: Store

    @State private var newTodoTitle = ""
    @State private var showGoalForm = false
    @State private var newGoalTitle = ""
    @State private var newGoalHasDeadline = false
    @State private var newGoalDeadline = Date().addingTimeInterval(7 * 24 * 3600)
    @FocusState private var todoFieldFocused: Bool

    public init(store: Store) {
        self.store = store
    }

    public var body: some View {
        let groups = store.todoGroups()
        let goals = store.sortedGoals()
        let scrollHeight = scrollContentHeight(
            activeCount: groups.active.count,
            doneCount: groups.doneToday.count,
            goalCount: goals.count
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
                        .padding(.bottom, 12)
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

    // MARK: - Sections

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

    private var footer: some View {
        HStack {
            Text("BarGoals")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            Spacer()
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
    private func scrollContentHeight(activeCount: Int, doneCount: Int, goalCount: Int) -> CGFloat {
        var height: CGFloat = 12 + 30
        if activeCount > 0 {
            height += 6 + CGFloat(activeCount) * LayoutMetrics.todoRowHeight
        }
        if doneCount > 0 {
            height += 10 + 18 + CGFloat(doneCount) * LayoutMetrics.doneRowHeight
        }
        height += 12 + 1
        height += 12 + 24
        if showGoalForm {
            height += 8 + LayoutMetrics.goalFormHeight
        }
        if goalCount > 0 {
            height += 8
                + CGFloat(goalCount) * LayoutMetrics.goalCardHeight
                + CGFloat(max(goalCount - 1, 0)) * LayoutMetrics.goalCardSpacing
        } else if !showGoalForm {
            height += 4 + 22
        }
        height += 12
        return height + 2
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
}
