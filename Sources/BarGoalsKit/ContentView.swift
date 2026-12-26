import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum AppTab: String, CaseIterable, Identifiable {
    case todos
    case focus
    case goals
    case roadmap
    case inspection
    case assistant

    var id: String { rawValue }

    var title: String {
        switch self {
        case .todos: return "待办"
        case .focus: return "专注"
        case .goals: return "目标"
        case .roadmap: return "路线图"
        case .inspection: return "巡检"
        case .assistant: return "AI助手"
        }
    }
}

enum TodoSubpage {
    case none
    case plan
    case history
}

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
    @State private var editingNoteItemID: UUID?
    @State private var editingNoteText = ""
    @State private var editingSessionID: UUID?
    @State private var editingStartDate = Date()
    @State private var editingEndDate = Date()
    @State private var editingStartSeconds = "0"
    @State private var editingEndSeconds = "0"
    @State private var focusDetail = false
    @State private var todoSubpage: TodoSubpage = .none
    @State private var planFreeHours = "2"
    @State private var planPrompt = ""
    @State private var assistantInput = ""
    @State private var assistantImageData: Data?
    @State private var assistantImageName: String?
    @State private var assistantImageMime = "image/png"
    @State private var showProfileEditor = false
    @State private var profileDraft = ""
    @State private var pasteMonitor: Any?
    @State private var popoverPin = PopoverPinController()
    @State private var popoverWindowBox = WeakWindowBox()
    @AppStorage("selectedTab") private var storedTab: String = AppTab.todos.rawValue
    @AppStorage(FocusFloatPanelSetting.key) private var showFocusFloatPanel: Bool = false

    private var selectedTab: AppTab {
        AppTab(rawValue: storedTab) ?? .todos
    }

    public init(store: Store, coordinator: InspectionCoordinator, defaults: UserDefaults = .standard) {
        self.store = store
        self.coordinator = coordinator
        _storedTab = AppStorage<String>(wrappedValue: AppTab.todos.rawValue, "selectedTab", store: defaults)
        _showFocusFloatPanel = AppStorage<Bool>(wrappedValue: false, FocusFloatPanelSetting.key, store: defaults)
    }

    public var body: some View {
        let tab = selectedTab
        let groups = store.todoGroups()
        let goals = tab == .goals ? store.sortedGoals() : []
        let roadmap = store.roadmap
        let report = coordinator.latestReport
        let error = coordinator.lastError
        let scrollHeight = scrollContentHeight(
            tab: tab,
            groups: groups,
            goals: goals,
            roadmap: roadmap,
            hasReport: report != nil,
            hasError: !(error ?? "").isEmpty
        )

        VStack(spacing: 0) {
            header(groups)
                .frame(height: LayoutMetrics.headerHeight)
            Divider()
            navBar
                .frame(height: LayoutMetrics.navBarHeight)
            Divider()
            ScrollView(.vertical, showsIndicators: true) {
                tabContent(tab, groups: groups, goals: goals, roadmap: roadmap, report: report, error: error)
            }
            .frame(height: min(scrollHeight, LayoutMetrics.maxScrollHeight))
            .id("\(tab.rawValue)|\(todoSubpage)|\(focusDetail)")
            Divider()
            footer
                .frame(height: LayoutMetrics.footerHeight)
        }
        .frame(width: LayoutMetrics.width)
        .background(PopoverWindowProbe { window in
            popoverWindowBox.window = window
            popoverPin.attach(to: window)
        })
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            guard let win = note.object as? NSWindow, win === popoverWindowBox.window else { return }
            coordinator.syncExternalChanges()
        }
        .onDisappear {
            popoverPin.reset()
        }
        .task {
            try? await Task.sleep(for: .milliseconds(120))
            if selectedTab == .todos, todoSubpage == .none { todoFieldFocused = true }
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

    // MARK: - Nav bar

    private var navBar: some View {
        HStack(spacing: 2) {
            ForEach(AppTab.allCases) { tab in
                let selected = tab == selectedTab
                Button {
                    if tab != selectedTab {
                        focusDetail = false
                        editingSessionID = nil
                        editingNoteItemID = nil
                        todoSubpage = .none
                    }
                    storedTab = tab.rawValue
                } label: {
                    Text(tab.title)
                        .font(.system(size: 12, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(selected ? Color.primary.opacity(0.12) : Color.clear)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
            }
        }
        .padding(.horizontal, 8)
    }

    // MARK: - Tab content

    @ViewBuilder
    private func tabContent(
        _ tab: AppTab,
        groups: TodoGroups,
        goals: [Goal],
        roadmap: Roadmap?,
        report: InspectionReport?,
        error: String?
    ) -> some View {
        switch tab {
        case .todos:
            switch todoSubpage {
            case .none:
                todoSection(groups)
                    .padding(.bottom, 12)
            case .plan:
                todoPlanPage
            case .history:
                todoHistoryPage
            }
        case .focus:
            if focusDetail {
                focusHistoryPage
            } else {
                focusPage
            }
        case .goals:
            goalSection(goals)
                .padding(.top, 12)
                .padding(.bottom, 12)
        case .roadmap:
            roadmapSection(roadmap)
                .padding(.top, 12)
                .padding(.bottom, 12)
        case .inspection:
            inspectionSection(report: report, error: error)
                .padding(.top, 12)
                .padding(.bottom, 12)
        case .assistant:
            assistantPage
        }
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
                            rowHeight: TodoRow.height(
                                for: todo,
                                carryLabel: carryLabel(for: todo),
                                base: LayoutMetrics.todoRowHeight
                            ),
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
                            rowHeight: TodoRow.height(
                                for: todo,
                                carryLabel: nil,
                                base: LayoutMetrics.doneRowHeight
                            ),
                            onToggle: { store.toggleTodo(id: todo.id) },
                            onDelete: { store.deleteTodo(id: todo.id) }
                        )
                    }
                }
                .padding(.horizontal, 8)
            }

            HStack(spacing: 8) {
                Button {
                    todoSubpage = .history
                } label: {
                    HStack(spacing: 2) {
                        Text("完成历史与统计")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer(minLength: 4)
                Button {
                    todoSubpage = .plan
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10))
                        Text("AI 规划今日待办")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .frame(height: 16)
            .padding(.horizontal, LayoutMetrics.hPad)
            .padding(.top, 10)
        }
    }

    // MARK: - Todo planning (子页面)

    private var todoPlanPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Text("AI 规划今日待办")
                    .font(.system(size: 13, weight: .semibold))
                HStack {
                    Button {
                        todoSubpage = .none
                    } label: {
                        HStack(spacing: 2) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 10, weight: .semibold))
                            Text("返回")
                                .font(.system(size: 12))
                        }
                        .foregroundStyle(Color.accentColor)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
            }
            .frame(height: 24)
            .padding(.horizontal, LayoutMetrics.hPad)
            .padding(.top, 12)

            HStack(spacing: 6) {
                Text("今日空闲")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                TextField("2", text: $planFreeHours)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .multilineTextAlignment(.center)
                    .frame(width: 52)
                Text("小时")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .frame(height: 28)
            .padding(.horizontal, LayoutMetrics.hPad)
            .padding(.top, 10)

            ZStack(alignment: .topLeading) {
                TextEditor(text: $planPrompt)
                    .font(.system(size: 12))
                    .scrollContentBackground(.hidden)
                if planPrompt.isEmpty {
                    Text("提示词（可选）：如「先推进截止最近的，多安排动手实践」")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 8)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
            }
            .frame(height: 60)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(Color.secondary.opacity(0.25))
            )
            .padding(.horizontal, LayoutMetrics.hPad)
            .padding(.top, 8)

            HStack(spacing: 8) {
                Button {
                    let minutes = TodoPlanParser.freeMinutes(from: planFreeHours)
                    Task { await coordinator.runTodoPlan(freeMinutes: minutes, prompt: planPrompt) }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11))
                        Text("让 AI 规划")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(coordinator.isPlanning)
                if coordinator.isPlanning {
                    ProgressView().controlSize(.small)
                    Text("规划中…")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .frame(height: 28)
            .padding(.horizontal, LayoutMetrics.hPad)
            .padding(.top, 8)

            if let error = coordinator.planError, !error.isEmpty {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.red)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(height: 18)
                    .padding(.horizontal, LayoutMetrics.hPad)
                    .padding(.top, 4)
            }

            if let plan = coordinator.todoPlan {
                Text(plan.summary)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(height: 16)
                    .padding(.horizontal, LayoutMetrics.hPad)
                    .padding(.top, 8)

                VStack(spacing: 0) {
                    ForEach(plan.items) { item in
                        todoPlanRow(item)
                            .frame(height: LayoutMetrics.planItemRowHeight)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 6)

                HStack(spacing: 8) {
                    Button("取消") {
                        coordinator.cancelTodoPlan()
                    }
                    .controlSize(.small)
                    Spacer()
                    Button("导入所选 \(coordinator.todoPlanSelection.count) 项") {
                        coordinator.applyTodoPlan()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(coordinator.todoPlanSelection.isEmpty)
                }
                .frame(height: 24)
                .padding(.horizontal, LayoutMetrics.hPad)
                .padding(.top, 8)
            }

            if let message = coordinator.planMessage, !message.isEmpty {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(height: 16)
                    .padding(.horizontal, LayoutMetrics.hPad)
                    .padding(.top, 8)
            }

            Color.clear.frame(height: 12)
        }
    }

    private func todoPlanRow(_ item: PlannedTodoItem) -> some View {
        let selected = coordinator.todoPlanSelection.contains(item.id)
        return HStack(spacing: 7) {
            Button {
                coordinator.toggleTodoPlanSelection(id: item.id)
            } label: {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(item.title)
                Text(planMeta(item))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
    }

    private func planMeta(_ item: PlannedTodoItem) -> String {
        var parts: [String] = []
        if let minutes = item.minutes, minutes > 0 {
            parts.append("约 \(minutes) 分钟")
        }
        if let reason = item.reason, !reason.isEmpty {
            parts.append(reason)
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Todo history & stats (子页面)

    private var todoHistoryPage: some View {
        let stats = TodoStats.doneStats(todos: store.todos)
        let completed = TodoStats.completed(store.todos)
        return VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Text("完成历史与统计")
                    .font(.system(size: 13, weight: .semibold))
                HStack {
                    Button {
                        todoSubpage = .none
                    } label: {
                        HStack(spacing: 2) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 10, weight: .semibold))
                            Text("返回")
                                .font(.system(size: 12))
                        }
                        .foregroundStyle(Color.accentColor)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
            }
            .frame(height: 24)
            .padding(.horizontal, LayoutMetrics.hPad)
            .padding(.top, 12)

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    focusStatColumn("今日", "\(stats.today) 项")
                    focusStatColumn("本周", "\(stats.week) 项")
                    focusStatColumn("本月", "\(stats.month) 项")
                }
                .frame(height: 34)
                .padding(.top, 10)
                Text("累计完成 \(stats.total) 项")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(height: 16)
                    .padding(.top, 4)
                todoWeekChart
                    .padding(.top, 8)
            }
            .padding(.horizontal, LayoutMetrics.hPad)
            .frame(maxWidth: .infinity, alignment: .leading)

            if completed.isEmpty {
                Text("还没有完成记录")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 22)
                    .padding(.top, 8)
            } else {
                VStack(spacing: 0) {
                    ForEach(completed) { todo in
                        HStack(spacing: 6) {
                            Text(Self.shortDateTimeFormatter.string(from: todo.completedAt ?? todo.createdAt))
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .fixedSize()
                            Text(todo.title)
                                .font(.system(size: 12))
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: 4)
                            Button {
                                store.deleteTodo(id: todo.id)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 16, height: 16)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("删除记录")
                        }
                        .padding(.horizontal, 6)
                        .frame(height: LayoutMetrics.historyRowHeight)
                        .contentShape(Rectangle())
                        .contextMenu {
                            Button("删除", role: .destructive) {
                                store.deleteTodo(id: todo.id)
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 8)
            }
            Color.clear.frame(height: 12)
        }
    }

    private var todoWeekChart: some View {
        let counts = TodoStats.last7DoneCounts(todos: store.todos)
        let maxCount = max(counts.max() ?? 0, 1)
        return HStack(alignment: .bottom, spacing: 6) {
            ForEach(Array(counts.enumerated()), id: \.offset) { index, count in
                VStack(spacing: 2) {
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(count > 0 ? Color.accentColor.opacity(0.85) : Color.primary.opacity(0.08))
                            .frame(height: count > 0 ? max(4, 40 * CGFloat(count) / CGFloat(maxCount)) : 3)
                    }
                    .frame(height: 40)
                    Text(weekdayLabel(daysFromToday: 6 - index))
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 56)
    }

    private func weekdayLabel(daysFromToday: Int) -> String {
        let cal = Calendar.current
        let day = cal.date(byAdding: .day, value: -daysFromToday, to: Date()) ?? Date()
        let labels = ["日", "一", "二", "三", "四", "五", "六"]
        return labels[cal.component(.weekday, from: day) - 1]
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

    // MARK: - Focus

    private var focusPage: some View {
        let sessionsToday = store.focusSessions.filter { Calendar.current.isDateInToday($0.startedAt) }
        let todayTotal = store.todayFocusDuration()
        return VStack(spacing: 0) {
            if store.focusStart != nil {
                Text(store.isFocusPaused ? "已暂停" : "专注中")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(height: 16)
                    .padding(.top, 16)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(FocusText.elapsed(store.focusElapsed(at: context.date)))
                        .font(.system(size: 30, weight: .semibold).monospacedDigit())
                        .frame(height: 40)
                }
                .padding(.top, 4)
                HStack(spacing: 8) {
                    if store.isFocusPaused {
                        Button {
                            store.resumeFocus()
                        } label: {
                            Label("继续", systemImage: "play.fill")
                                .frame(minWidth: 72)
                        }
                        .buttonStyle(.borderedProminent)
                    } else {
                        Button {
                            store.pauseFocus()
                        } label: {
                            Label("暂停", systemImage: "pause.fill")
                                .frame(minWidth: 72)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    Button {
                        store.stopFocus()
                        editingSessionID = nil
                    } label: {
                        Label("结束", systemImage: "stop.fill")
                            .frame(minWidth: 72)
                    }
                    .buttonStyle(.bordered)
                }
                .frame(height: 30)
                .padding(.top, 12)
                Text(focusSummary(sessionsToday: sessionsToday.count, todayTotal: todayTotal))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(height: 16)
                    .padding(.top, 8)
            } else {
                Text("今日专注")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(height: 16)
                    .padding(.top, 16)
                Text(todayTotal > 0 ? Self.formatFocusDuration(todayTotal) : "0 分钟")
                    .font(.system(size: 30, weight: .semibold).monospacedDigit())
                    .frame(height: 40)
                    .padding(.top, 4)
                Button {
                    store.startFocus()
                } label: {
                    Label("开始专注", systemImage: "play.fill")
                        .frame(minWidth: 96)
                }
                .buttonStyle(.borderedProminent)
                .frame(height: 30)
                .padding(.top, 12)
                Text(focusSummary(sessionsToday: sessionsToday.count, todayTotal: todayTotal))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(height: 16)
                    .padding(.top, 8)
            }
            ZStack {
                Button {
                    editingSessionID = nil
                    focusDetail = true
                } label: {
                    HStack(spacing: 2) {
                        Text("历史记录与统计")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                HStack {
                    Spacer()
                    Toggle("悬浮卡片", isOn: $showFocusFloatPanel)
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .help("小卡片悬浮在所有窗口之上，可拖动")
                        .accessibilityLabel("悬浮卡片")
                }
            }
            .frame(height: 16)
            .padding(.top, 8)
            Color.clear.frame(height: 12)
        }
    }

    private func focusSummary(sessionsToday: Int, todayTotal: TimeInterval) -> String {
        if sessionsToday == 0 {
            return "还没有专注记录，完成后可在「历史」查看"
        }
        return "今日 \(sessionsToday) 次 · 合计 \(Self.formatFocusDuration(todayTotal))"
    }

    // MARK: - Focus history & stats (子页面)

    private var focusHistoryPage: some View {
        let stats = focusStats()
        let sessions = store.focusSessions.sorted { $0.startedAt > $1.startedAt }
        return VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Text("专注记录与统计")
                    .font(.system(size: 13, weight: .semibold))
                HStack {
                    Button {
                        editingSessionID = nil
                        focusDetail = false
                    } label: {
                        HStack(spacing: 2) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 10, weight: .semibold))
                            Text("返回")
                                .font(.system(size: 12))
                        }
                        .foregroundStyle(Color.accentColor)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
            }
            .frame(height: 24)
            .padding(.horizontal, LayoutMetrics.hPad)
            .padding(.top, 12)

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    focusStatColumn("今日", Self.formatFocusDuration(stats.today))
                    focusStatColumn("本周", Self.formatFocusDuration(stats.week))
                    focusStatColumn("本月", Self.formatFocusDuration(stats.month))
                }
                .frame(height: 34)
                .padding(.top, 10)
                Text("累计 \(stats.count) 次 · 总计 \(Self.formatFocusDuration(stats.total))")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(height: 16)
                    .padding(.top, 4)
                focusWeekChart
                    .padding(.top, 8)
            }
            .padding(.horizontal, LayoutMetrics.hPad)
            .frame(maxWidth: .infinity, alignment: .leading)

            if sessions.isEmpty {
                Text("还没有专注记录")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 22)
                    .padding(.top, 8)
            } else {
                VStack(spacing: 0) {
                    ForEach(sessions) { session in
                        focusRow(session)
                            .frame(height: editingSessionID == session.id
                                ? LayoutMetrics.historyEditHeight
                                : LayoutMetrics.historyRowHeight)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 8)
            }
            Color.clear.frame(height: 12)
        }
    }

    private func focusStatColumn(_ label: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var focusWeekChart: some View {
        let days = last7FocusDays()
        let maxDuration = max(days.map(\.duration).max() ?? 0, 1)
        return HStack(alignment: .bottom, spacing: 6) {
            ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                VStack(spacing: 2) {
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(day.duration > 0 ? Color.accentColor.opacity(0.85) : Color.primary.opacity(0.08))
                            .frame(height: day.duration > 0 ? max(4, 40 * CGFloat(day.duration / maxDuration)) : 3)
                    }
                    .frame(height: 40)
                    Text(day.label)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 56)
    }

    private func focusStats() -> (count: Int, total: TimeInterval, today: TimeInterval, week: TimeInterval, month: TimeInterval) {
        let cal = Calendar.current
        let now = Date()
        var total: TimeInterval = 0
        var today: TimeInterval = 0
        var week: TimeInterval = 0
        var month: TimeInterval = 0
        for session in store.focusSessions {
            total += session.duration
            if cal.isDateInToday(session.startedAt) { today += session.duration }
            if cal.isDate(session.startedAt, equalTo: now, toGranularity: .weekOfYear) { week += session.duration }
            if cal.isDate(session.startedAt, equalTo: now, toGranularity: .month) { month += session.duration }
        }
        return (store.focusSessions.count, total, today, week, month)
    }

    private func last7FocusDays() -> [(label: String, duration: TimeInterval)] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let weekdayLabels = ["日", "一", "二", "三", "四", "五", "六"]
        return (0..<7).reversed().map { offset in
            let day = cal.date(byAdding: .day, value: -offset, to: today) ?? today
            let label = weekdayLabels[cal.component(.weekday, from: day) - 1]
            let duration = store.focusSessions
                .filter { cal.isDate($0.startedAt, inSameDayAs: day) }
                .reduce(0) { $0 + $1.duration }
            return (label, duration)
        }
    }

    @ViewBuilder
    private func focusRow(_ session: FocusSession) -> some View {
        if editingSessionID == session.id {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("开始")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, alignment: .leading)
                    DatePicker("", selection: $editingStartDate, displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden()
                        .datePickerStyle(.compact)
                        .controlSize(.small)
                    TextField("秒", text: $editingStartSeconds)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .multilineTextAlignment(.center)
                        .frame(width: 34)
                    Text("秒")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .frame(height: 26)
                HStack(spacing: 6) {
                    Text("结束")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, alignment: .leading)
                    DatePicker("", selection: $editingEndDate, displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden()
                        .datePickerStyle(.compact)
                        .controlSize(.small)
                    TextField("秒", text: $editingEndSeconds)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .multilineTextAlignment(.center)
                        .frame(width: 34)
                    Text("秒")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .frame(height: 26)
                HStack(spacing: 6) {
                    if editingTimes == nil {
                        Text("时间无效：结束需不早于开始，秒为 0-59")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.red)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Button("取消") { editingSessionID = nil }
                        .controlSize(.small)
                    Button("保存") { commitFocusEdit(session) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(editingTimes == nil)
                }
                .frame(height: 22)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
        } else {
            HStack(spacing: 6) {
                Text(focusRangeText(session))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(Self.formatFocusDuration(session.duration))
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                Button {
                    startEditingFocus(session)
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("修改起止时间")
                Button {
                    store.deleteFocusSession(id: session.id)
                    if editingSessionID == session.id { editingSessionID = nil }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("删除记录")
            }
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
            .contextMenu {
                Button("修改起止时间") {
                    startEditingFocus(session)
                }
                Button("删除", role: .destructive) {
                    store.deleteFocusSession(id: session.id)
                }
            }
        }
    }

    private func startEditingFocus(_ session: FocusSession) {
        let cal = Calendar.current
        editingStartDate = session.startedAt
        editingEndDate = session.endedAt
        editingStartSeconds = String(cal.component(.second, from: session.startedAt))
        editingEndSeconds = String(cal.component(.second, from: session.endedAt))
        editingSessionID = session.id
    }

    private var editingTimes: (start: Date, end: Date)? {
        guard let start = Self.composeTime(date: editingStartDate, secondsText: editingStartSeconds),
              let end = Self.composeTime(date: editingEndDate, secondsText: editingEndSeconds),
              end >= start else { return nil }
        return (start, end)
    }

    private static func composeTime(date: Date, secondsText: String) -> Date? {
        let trimmed = secondsText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let seconds = Int(trimmed), (0...59).contains(seconds) else { return nil }
        let cal = Calendar.current
        var comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        comps.second = seconds
        return cal.date(from: comps)
    }

    private func commitFocusEdit(_ session: FocusSession) {
        guard let times = editingTimes else { return }
        store.updateFocusSession(
            id: session.id,
            endedAt: times.end,
            duration: times.end.timeIntervalSince(times.start)
        )
        editingSessionID = nil
    }

    private func focusRangeText(_ session: FocusSession) -> String {
        let start = Self.focusStartFormatter.string(from: session.startedAt)
        let end: String
        if Calendar.current.isDate(session.startedAt, inSameDayAs: session.endedAt) {
            end = Self.focusTimeFormatter.string(from: session.endedAt)
        } else {
            end = Self.focusStartFormatter.string(from: session.endedAt)
        }
        return start + "–" + end
    }

    private static func formatFocusDuration(_ duration: TimeInterval) -> String {
        if duration < 60 { return "\(Int(duration.rounded())) 秒" }
        let minutes = Int((duration / 60).rounded())
        if minutes < 60 { return "\(minutes) 分钟" }
        let h = minutes / 60
        let m = minutes % 60
        return m == 0 ? "\(h) 小时" : "\(h) 小时 \(m) 分"
    }

    private static let focusStartFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M/d HH:mm"
        return f
    }()

    private static let focusTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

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
                            editingNoteItemID: editingNoteItemID,
                            editingNoteText: $editingNoteText,
                            onToggleExpand: {
                                if expandedStages.contains(stage.id) {
                                    expandedStages.remove(stage.id)
                                } else {
                                    expandedStages.insert(stage.id)
                                }
                            },
                            onSetItemDone: { id, done in
                                store.setRoadmapItemDone(id: id, done: done)
                            },
                            onBeginEditNote: { item in
                                editingNoteText = item.note ?? ""
                                editingNoteItemID = item.id
                            },
                            onCommitNoteEdit: { item in
                                store.setRoadmapItemNote(id: item.id, note: editingNoteText)
                                editingNoteItemID = nil
                            },
                            onCancelNoteEdit: {
                                editingNoteItemID = nil
                            }
                        )
                    }
                }
                .padding(.horizontal, LayoutMetrics.hPad)
                .padding(.top, 8)
            } else {
                Text("还没有学习路线，在设置里贴文字导入")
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
                Text(coordinator.config.isInspectionConfigured ? "还没有巡检记录" : "先在设置里配置 DeepSeek 与巡检资料位置")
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

    // MARK: - AI Assistant

    private var assistantPage: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text("AI 助手")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button {
                    coordinator.clearAssistantChat()
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(coordinator.assistantMessages.isEmpty || coordinator.isAssistantResponding)
                .help("清空对话")
                .accessibilityLabel("清空对话")
                Button {
                    if showProfileEditor {
                        showProfileEditor = false
                    } else {
                        profileDraft = coordinator.userProfile
                        showProfileEditor = true
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "person.text.rectangle")
                            .font(.system(size: 10))
                        Text(showProfileEditor ? "返回对话" : "档案")
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("查看/编辑 AI 维护的用户档案")
            }
            .frame(height: 30)
            .padding(.horizontal, 12)
            Divider()
            if showProfileEditor {
                profileEditorView
            } else {
                chatBody
            }
        }
        .frame(height: LayoutMetrics.assistantPageHeight)
    }

    private var chatBody: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 10) {
                    if coordinator.assistantMessages.isEmpty && !coordinator.isAssistantResponding {
                        Text("可以问目标/路线图的事，或直接让我改（如「把某目标进度改成 60%」「阶段一的某条已完成」「给某条加个备注」）；改动会列为建议，点「应用」才生效。")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(coordinator.assistantMessages) { message in
                        assistantMessageView(message)
                    }
                    if coordinator.isAssistantResponding {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("思考中…")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let error = coordinator.assistantError, !error.isEmpty {
                        Text(error)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ChatBottomPin(
                        messageCount: coordinator.assistantMessages.count,
                        isResponding: coordinator.isAssistantResponding
                    )
                    .frame(width: 0, height: 0)
                }
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            VStack(spacing: 6) {
                if let data = assistantImageData, let image = NSImage(data: data) {
                    HStack(spacing: 6) {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 44, height: 32)
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        Text(assistantImageName ?? "图片")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Button {
                            assistantImageData = nil
                            assistantImageName = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                }
                HStack(alignment: .bottom, spacing: 8) {
                    Button {
                        pickImage { data, name, mime in
                            assistantImageData = data
                            assistantImageName = name
                            assistantImageMime = mime
                        }
                    } label: {
                        Image(systemName: "photo")
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .frame(height: 32)
                    .buttonStyle(.plain)
                    .help("添加图片")
                    .disabled(coordinator.isAssistantResponding)
                    AutoGrowInput(
                        text: $assistantInput,
                        placeholder: "给 AI 助手发消息…",
                        minHeight: 32,
                        maxHeight: 108,
                        isEnabled: !coordinator.isAssistantResponding,
                        onSubmit: sendAssistant,
                        onPasteImage: { data, name, mime in
                            assistantImageData = data
                            assistantImageName = name
                            assistantImageMime = mime
                        }
                    )
                    .help("回车发送，Shift+回车换行")
                    Button("发送", action: sendAssistant)
                        .frame(height: 32)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(
                            coordinator.isAssistantResponding
                                || (assistantInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    && assistantImageData == nil)
                        )
                }
                .padding(.horizontal, 12)
            }
            .padding(.vertical, 8)
        }
        .onAppear {
            if pasteMonitor == nil {
                pasteMonitor = ClipboardImage.installPasteMonitor { event in
                    guard event.window === popoverWindowBox.window,
                          selectedTab == .assistant, !showProfileEditor,
                          !coordinator.isAssistantResponding else { return false }
                    guard let clipboard = ClipboardImage.read() else { return false }
                    assistantImageData = clipboard.data
                    assistantImageName = clipboard.name
                    assistantImageMime = clipboard.mime
                    return true
                }
            }
        }
        .onDisappear {
            ClipboardImage.removeMonitor(pasteMonitor)
            pasteMonitor = nil
        }
    }

    private var profileEditorView: some View {
        VStack(spacing: 0) {
            ScrollView {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $profileDraft)
                        .font(.system(size: 12))
                        .scrollContentBackground(.hidden)
                        .padding(6)
                    if profileDraft.isEmpty {
                        Text("AI 助手会在对话中自动记录与目标相关的个人信息；也可以在这里手动编辑。")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                            .padding(.top, 13)
                            .padding(.leading, 12)
                            .allowsHitTesting(false)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
            Divider()
            HStack(spacing: 8) {
                Text("保存在 profile.md，每轮对话都会带给 AI 助手")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button("取消") {
                    showProfileEditor = false
                }
                .controlSize(.small)
                Button("保存") {
                    coordinator.saveUserProfile(profileDraft)
                    showProfileEditor = false
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
        }
    }

    private func sendAssistant() {
        let text = assistantInput
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || assistantImageData != nil else { return }
        Task {
            let ok = await coordinator.sendAssistantMessage(text, imageData: assistantImageData, imageMime: assistantImageMime)
            if ok {
                assistantInput = ""
                assistantImageData = nil
                assistantImageName = nil
            }
        }
    }

    private func pickImage(_ onPicked: @escaping (Data, String, String) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) {
            onPicked(data, url.lastPathComponent, Self.imageMimeType(for: url))
        }
    }

    private static func imageMimeType(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        default: return "image/png"
        }
    }

    @ViewBuilder
    private func assistantMessageView(_ message: AssistantMessage) -> some View {
        let isUser = message.role == "user"
        VStack(alignment: isUser ? .trailing : .leading, spacing: 6) {
            HStack {
                if isUser { Spacer(minLength: 36) }
                VStack(alignment: isUser ? .trailing : .leading, spacing: 4) {
                    if let file = message.imageFile,
                       let image = ChatThumbs.image(named: file, in: coordinator.imagesDirURL) {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 180, maxHeight: 140)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    if !message.content.isEmpty {
                        ChatText(text: message.content)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(isUser ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06))
                )
                if !isUser { Spacer(minLength: 36) }
            }
            if !isUser, message.profileUpdated == true {
                HStack(spacing: 3) {
                    Image(systemName: "person.text.rectangle")
                        .font(.system(size: 9))
                    Text("已更新用户档案")
                        .font(.system(size: 10))
                }
                .foregroundStyle(.secondary)
            }
            if !isUser, let actions = message.actions {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(actions) { action in
                        assistantActionRow(action, message: message)
                    }
                    let pendingCount = message.pendingActions.count
                    if pendingCount > 1 {
                        Button("一键应用本轮建议（\(pendingCount) 项）") {
                            coordinator.applyAllAssistantActions(messageID: message.id)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
    }

    private func assistantActionRow(_ action: AssistantAction, message: AssistantMessage) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Text(action.summaryText)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if action.applied == true {
                Text("已应用")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.green)
            } else if action.ignored == true {
                Text("已忽略")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                Button("忽略") {
                    coordinator.ignoreAssistantAction(messageID: message.id, actionID: action.id)
                }
                .controlSize(.small)
                Button("应用") {
                    coordinator.applyAssistantAction(messageID: message.id, actionID: action.id)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.04))
        )
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 10) {
            Text("BarGoals")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            if let saveError = store.lastSaveError, !saveError.isEmpty {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .help(saveError)
            }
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

    /// 与各页视图里写死的 padding / 行高保持一致。
    private func scrollContentHeight(
        tab: AppTab,
        groups: TodoGroups,
        goals: [Goal],
        roadmap: Roadmap?,
        hasReport: Bool,
        hasError: Bool
    ) -> CGFloat {
        var height: CGFloat
        switch tab {
        case .todos:
            switch todoSubpage {
            case .none:
                height = 12 + 30
                if !groups.active.isEmpty {
                    height += 6
                    for todo in groups.active {
                        height += TodoRow.height(for: todo, carryLabel: carryLabel(for: todo), base: LayoutMetrics.todoRowHeight)
                    }
                }
                if !groups.doneToday.isEmpty {
                    height += 10 + 18
                    for todo in groups.doneToday {
                        height += TodoRow.height(for: todo, carryLabel: nil, base: LayoutMetrics.doneRowHeight)
                    }
                }
                height += 10 + 16
                height += 12
            case .plan:
                height = 12 + 24
                height += 10 + 28
                height += 8 + 60
                height += 8 + 28
                if let error = coordinator.planError, !error.isEmpty {
                    height += 4 + 18
                }
                if let plan = coordinator.todoPlan {
                    height += 8 + 16
                    height += 6 + CGFloat(plan.items.count) * LayoutMetrics.planItemRowHeight
                    height += 8 + 24
                }
                if let message = coordinator.planMessage, !message.isEmpty {
                    height += 8 + 16
                }
                height += 12
            case .history:
                let count = store.todos.reduce(0) { $0 + ($1.isDone && $1.completedAt != nil ? 1 : 0) }
                height = 12 + 24
                height += 10 + 34 + 4 + 16 + 8 + 56
                height += 8 + (count == 0 ? 22 : CGFloat(count) * LayoutMetrics.historyRowHeight)
                height += 12
            }
        case .focus:
            if focusDetail {
                let count = store.focusSessions.count
                let editingOpen = editingSessionID != nil && store.focusSessions.contains(where: { $0.id == editingSessionID })
                height = 12 + 24
                height += 10 + 34 + 4 + 16 + 8 + 56
                if count == 0 {
                    height += 8 + 22
                } else {
                    height += 8 + CGFloat(count) * LayoutMetrics.historyRowHeight
                    if editingOpen {
                        height += LayoutMetrics.historyEditHeight - LayoutMetrics.historyRowHeight
                    }
                }
                height += 12
            } else {
                height = LayoutMetrics.focusPageHeight
            }
        case .goals:
            height = 12 + 24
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
            height += 12
        case .roadmap:
            height = 12 + 24
            if let roadmap, !roadmap.stages.isEmpty {
                height += 8
                for (index, stage) in roadmap.stages.enumerated() {
                    if index > 0 { height += LayoutMetrics.stageSpacing }
                    height += LayoutMetrics.stageRowHeight
                    if expandedStages.contains(stage.id) {
                        for item in stage.items {
                            height += LayoutMetrics.stageItemRowHeight
                            if item.id == editingNoteItemID {
                                height += LayoutMetrics.stageItemEditHeight
                            } else if !(item.note ?? "").isEmpty {
                                height += LayoutMetrics.stageItemNoteHeight
                            }
                        }
                    }
                }
            } else {
                height += 4 + 22
            }
            height += 12
        case .inspection:
            height = 12 + 24
            height += hasReport ? (4 + LayoutMetrics.inspectionCardHeight) : (4 + 22)
            if hasError {
                height += 4 + 18
            }
            height += 12
        case .assistant:
            height = LayoutMetrics.assistantPageHeight - 2
        }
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

    private static let shortDateTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "M/d HH:mm"
        return formatter
    }()

    private static let reportDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter
    }()
}
