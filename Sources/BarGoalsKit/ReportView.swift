import SwiftUI
import AppKit
import UniformTypeIdentifiers

public struct ReportView: View {
    @ObservedObject var store: Store
    @ObservedObject var coordinator: InspectionCoordinator
    @State private var chatInput = ""
    @State private var chatImageData: Data?
    @State private var chatImageName: String?
    @State private var chatImageMime = "image/png"
    @State private var pasteMonitor: Any?
    @State private var reportWindowBox = WeakWindowBox()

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
            if coordinator.latestReport != nil {
                chatInputBar
                Divider()
            }
            bottomBar
        }
        .frame(minWidth: 460, minHeight: 460)
        .background(PopoverWindowProbe { reportWindowBox.window = $0 })
        .onAppear {
            if pasteMonitor == nil {
                pasteMonitor = ClipboardImage.installPasteMonitor { event in
                    guard event.window === reportWindowBox.window, !coordinator.isChatting else { return false }
                    guard let clipboard = ClipboardImage.read() else { return false }
                    chatImageData = clipboard.data
                    chatImageName = clipboard.name
                    chatImageMime = clipboard.mime
                    return true
                }
            }
        }
        .onDisappear {
            ClipboardImage.removeMonitor(pasteMonitor)
            pasteMonitor = nil
        }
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
            Text(report.sourceNote ?? "巡检范围：上次巡检之后的变更（首次回看最近 \(coordinator.config.lookbackDays) 天）。")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)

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

            chatSection(report)
        }
    }

    // MARK: - Chat with the report

    @ViewBuilder
    private func chatSection(_ report: InspectionReport) -> some View {
        let history = report.chatHistory ?? []
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("继续对话")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                if !history.isEmpty {
                    Button("清空对话") {
                        coordinator.clearChatHistory()
                    }
                    .controlSize(.small)
                    .disabled(coordinator.isChatting)
                }
            }
            if history.isEmpty && !coordinator.isChatting {
                Text("可以在下方输入，解释你的情况、补充背景或继续追问。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            ForEach(history) { message in
                VStack(alignment: .leading, spacing: 6) {
                    chatBubble(message)
                    if message.role != "user", let actions = message.actions, !actions.isEmpty {
                        ForEach(actions) { action in
                            chatActionRow(action, message: message)
                        }
                        let pendingCount = message.pendingActions.count
                        if pendingCount > 1 {
                            Button("一键应用本轮建议（\(pendingCount) 项）") {
                                coordinator.applyAllChatActions(messageID: message.id)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if coordinator.isChatting {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("思考中…")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            if let error = coordinator.chatError, !error.isEmpty {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func chatBubble(_ message: ChatMessage) -> some View {
        let isUser = message.role == "user"
        return HStack {
            if isUser { Spacer(minLength: 40) }
            VStack(alignment: isUser ? .trailing : .leading, spacing: 4) {
                if let file = message.imageFile,
                   let image = ChatThumbs.image(named: file, in: coordinator.imagesDirURL) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 220, maxHeight: 160)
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
            if !isUser { Spacer(minLength: 40) }
        }
    }

    private func chatActionRow(_ action: AssistantAction, message: ChatMessage) -> some View {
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
                    coordinator.ignoreChatAction(messageID: message.id, actionID: action.id)
                }
                .controlSize(.small)
                Button("应用") {
                    coordinator.applyChatAction(messageID: message.id, actionID: action.id)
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

    private var chatInputBar: some View {
        VStack(spacing: 6) {
            if let data = chatImageData, let image = NSImage(data: data) {
                HStack(spacing: 6) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 44, height: 32)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    Text(chatImageName ?? "图片")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Button {
                        chatImageData = nil
                        chatImageName = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    Spacer(minLength: 0)
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                Button {
                    pickChatImage()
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
                .disabled(coordinator.isChatting)
                AutoGrowInput(
                    text: $chatInput,
                    placeholder: "和巡检结果继续对话：解释你的情况或提问…",
                    minHeight: 32,
                    maxHeight: 108,
                    isEnabled: !coordinator.isChatting,
                    onSubmit: sendChat,
                    onPasteImage: { data, name, mime in
                        chatImageData = data
                        chatImageName = name
                        chatImageMime = mime
                    }
                )
                .help("回车发送，Shift+回车换行")
                Button("发送", action: sendChat)
                    .frame(height: 32)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(
                        coordinator.isChatting
                            || (chatInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                && chatImageData == nil)
                    )
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func pickChatImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) {
            chatImageData = data
            chatImageName = url.lastPathComponent
            switch url.pathExtension.lowercased() {
            case "jpg", "jpeg": chatImageMime = "image/jpeg"
            case "gif": chatImageMime = "image/gif"
            case "webp": chatImageMime = "image/webp"
            default: chatImageMime = "image/png"
            }
        }
    }

    private func sendChat() {
        let text = chatInput
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || chatImageData != nil else { return }
        Task {
            let ok = await coordinator.sendChatMessage(text, imageData: chatImageData, imageMime: chatImageMime)
            if ok {
                chatInput = ""
                chatImageData = nil
                chatImageName = nil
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
            let cur = current.map { "（当前 \(PromptText.percent($0))）" } ?? ""
            Text("建议进度 \(PromptText.percent(s.suggestedProgress))\(cur)")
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
