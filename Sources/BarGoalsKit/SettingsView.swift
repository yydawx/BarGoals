import SwiftUI

public struct SettingsView: View {
    @ObservedObject var store: Store
    @ObservedObject var coordinator: InspectionCoordinator

    @State private var draft = AppConfig()
    @State private var inspectTime = Date()
    @State private var saveStatus = ""
    @State private var githubStatus = ""
    @State private var llmStatus = ""
    @State private var importText = ""
    @State private var isTestingLLM = false
    @State private var isTestingSource = false

    public init(store: Store, coordinator: InspectionCoordinator) {
        self.store = store
        self.coordinator = coordinator
    }

    public var body: some View {
        Form {
            Section("巡检时间") {
                DatePicker("每日巡检时间", selection: $inspectTime, displayedComponents: .hourAndMinute)
                Text("到点自动巡检；错过（如睡眠）会在 App 启动后补跑。也可在面板里点「立即巡检」。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Section("DeepSeek") {
                TextField("Base URL", text: $draft.llmBaseURL)
                TextField("模型", text: $draft.llmModel)
                SecureField("API Key", text: $draft.llmAPIKey)
                HStack(spacing: 8) {
                    Button("测试 DeepSeek 连接") {
                        llmStatus = "测试中…"
                        Task { @MainActor in
                            isTestingLLM = true
                            defer { isTestingLLM = false }
                            llmStatus = await coordinator.testLLM(draft: draft)
                        }
                    }
                    .disabled(isTestingLLM)
                    Text(llmStatus)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(llmStatus)
                }
            }

            Section("巡检资料位置") {
                TextField("本地目录或 URL 链接", text: $draft.repo)
                TextField("分支", text: $draft.branch)
                TextField("子目录（可选）", text: $draft.notesPath)
                SecureField("Token（可选）", text: $draft.githubToken)
                HStack(spacing: 8) {
                    Button("测试资料源连接") {
                        githubStatus = "测试中…"
                        Task { @MainActor in
                            isTestingSource = true
                            defer { isTestingSource = false }
                            githubStatus = await coordinator.testSource(draft: draft)
                        }
                    }
                    .disabled(isTestingSource)
                    Text(githubStatus)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(githubStatus)
                }
            }

            Section {
                HStack {
                    Button("保存设置") { saveDraft() }
                        .buttonStyle(.borderedProminent)
                    Text(saveStatus)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("配置存于 ~/Library/Application Support/BarGoals/config.json（含密钥，权限 600）")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
            }

            Section("导入目标与学习路线（贴文字，AI 抽取）") {
                TextEditor(text: $importText)
                    .font(.system(size: 12))
                    .frame(height: 130)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.secondary.opacity(0.3))
                    )
                HStack(spacing: 8) {
                    Button("让 AI 抽取") {
                        Task { await coordinator.runImport(text: importText, draft: draft) }
                    }
                    .disabled(coordinator.isImporting || importText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if coordinator.isImporting {
                        ProgressView().controlSize(.small)
                        Text("LLM 抽取中…")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !importText.isEmpty {
                        Button("清空") { importText = "" }
                            .controlSize(.small)
                    }
                }
                Text("把目标/路线图相关的文字贴到上面（Markdown、大纲、随手记都行），DeepSeek 抽取成结构化目标和路线图；先预览，确认后才写入。已有进度/勾选不会被覆盖。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)

                if let error = coordinator.importError {
                    Text(error)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let plan = coordinator.importPlan {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(plan.summaryLines, id: \.self) { line in
                            Text("· " + line)
                                .font(.system(size: 12))
                        }
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
                    HStack(spacing: 8) {
                        Button("应用导入") { coordinator.applyImport() }
                            .buttonStyle(.borderedProminent)
                        Button("取消") { coordinator.cancelImport() }
                    }
                }
                if let message = coordinator.importMessage {
                    Text(message)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 540, height: 720)
        .onAppear {
            // 每次打开都从磁盘重读，避免覆盖手改过的 config.json
            loadDraft()
        }
    }

    private func loadDraft() {
        coordinator.reloadConfigFromDiskIfChanged()
        draft = coordinator.loadConfigDraft()
        var comps = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        comps.hour = draft.inspectHour
        comps.minute = draft.inspectMinute
        inspectTime = Calendar.current.date(from: comps) ?? Date()
    }

    private func saveDraft() {
        var c = draft
        let comps = Calendar.current.dateComponents([.hour, .minute], from: inspectTime)
        c.inspectHour = comps.hour ?? 22
        c.inspectMinute = comps.minute ?? 30
        do {
            try coordinator.saveConfig(c)
            draft = c
            saveStatus = "已保存"
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                if saveStatus == "已保存" { saveStatus = "" }
            }
        } catch {
            saveStatus = "保存失败：\(error.localizedDescription)"
        }
    }
}
