import AppKit
import SwiftUI

enum LayoutMetrics {
    static let width: CGFloat = 340
    static let maxScrollHeight: CGFloat = 520
    static let headerHeight: CGFloat = 52
    static let footerHeight: CGFloat = 34
    static let hPad: CGFloat = 14
    static let todoRowHeight: CGFloat = 28
    static let doneRowHeight: CGFloat = 24
    static let goalCardHeight: CGFloat = 64
    static let goalCardSpacing: CGFloat = 8
    static let goalFormHeight: CGFloat = 84
    static let stageRowHeight: CGFloat = 26
    static let stageItemRowHeight: CGFloat = 24
    static let stageItemNoteHeight: CGFloat = 26
    static let stageItemEditHeight: CGFloat = 78
    static let stageSpacing: CGFloat = 6
    static let historyRowHeight: CGFloat = 28
    static let historyEditHeight: CGFloat = 106
    static let planItemRowHeight: CGFloat = 40
    static let focusPageHeight: CGFloat = 178
    static let navBarHeight: CGFloat = 36
    static let assistantPageHeight: CGFloat = 470
    static let inspectionCardHeight: CGFloat = 66
}

enum TextMeasure {
    static func height(_ text: String, font: NSFont, width: CGFloat) -> CGFloat {
        let rect = (text as NSString).boundingRect(
            with: CGSize(width: max(1, width), height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        return ceil(rect.height)
    }

    static func width(_ text: String, font: NSFont) -> CGFloat {
        let rect = (text as NSString).boundingRect(
            with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        return ceil(rect.width)
    }
}

enum FocusText {
    static func elapsed(_ elapsed: TimeInterval) -> String {
        let total = max(0, Int(elapsed))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%02d:%02d", m, s)
    }
}

struct ChatText: View {
    static let linesPerChunk = 12
    static let collapseThresholdLines = 60
    static let previewLines = 12

    let text: String
    var font: Font = .system(size: 12.5)

    @State private var expanded = false

    var body: some View {
        let lines = text.components(separatedBy: "\n")
        if lines.count > Self.collapseThresholdLines {
            if expanded {
                VStack(alignment: .leading, spacing: 4) {
                    toggleButton("收起全文", systemImage: "chevron.up") { expanded = false }
                    chunksView(Self.chunks(lines))
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    chunksView(Self.chunks(Array(lines.prefix(Self.previewLines))))
                    toggleButton("展开全文（共 \(lines.count) 行）", systemImage: "chevron.down") { expanded = true }
                }
            }
        } else {
            chunksView(Self.chunks(lines))
        }
    }

    static func chunks(_ lines: [String]) -> [String] {
        guard lines.count > linesPerChunk else { return [lines.joined(separator: "\n")] }
        var out: [String] = []
        var start = 0
        while start < lines.count {
            out.append(lines[start..<min(start + linesPerChunk, lines.count)].joined(separator: "\n"))
            start += linesPerChunk
        }
        return out
    }

    @ViewBuilder
    private func chunksView(_ chunks: [String]) -> some View {
        if chunks.count == 1 {
            chunkText(chunks[0])
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(chunks.indices, id: \.self) { index in
                    chunkText(chunks[index])
                }
            }
        }
    }

    private func chunkText(_ chunk: String) -> some View {
        Text(chunk)
            .font(font)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func toggleButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 2) {
                Text(title)
                Image(systemName: systemImage)
                    .font(.system(size: 8, weight: .semibold))
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Color.accentColor)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct TodoRow: View {
    let todo: Todo
    let carryLabel: String?
    let rowHeight: CGFloat
    let onToggle: () -> Void
    let onDelete: () -> Void

    @State private var hovering = false

    private static let titleFont = NSFont.systemFont(ofSize: 13)
    private static let carryFont = NSFont.systemFont(ofSize: 10)
    private static let rowContentWidth: CGFloat = LayoutMetrics.width - 16 - 12

    /// 行高：单行用 base；长标题换行后按实测文本高度增长。
    static func height(for todo: Todo, carryLabel: String?, base: CGFloat) -> CGFloat {
        var titleWidth = rowContentWidth - 18 - 8 - 16 - 8
        if let carryLabel, !carryLabel.isEmpty {
            titleWidth -= TextMeasure.width(carryLabel, font: carryFont) + 8
        }
        let textHeight = TextMeasure.height(todo.title, font: titleFont, width: titleWidth)
        return max(base, textHeight + 12)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Button(action: onToggle) {
                Image(systemName: todo.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15))
                    .foregroundStyle(todo.isDone ? Color.accentColor : Color.secondary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 5)
            .help(todo.isDone ? "标为未完成" : "标为已完成")
            .accessibilityLabel(todo.isDone ? "标为未完成" : "标为已完成")

            Text(todo.title)
                .font(.system(size: 13))
                .strikethrough(todo.isDone, color: .secondary)
                .foregroundStyle(todo.isDone ? Color.secondary : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding(.top, 6)

            if let carryLabel {
                Text(carryLabel)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.top, 8)
            }

            Button(action: onDelete) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("删除待办")
            .accessibilityLabel("删除待办")
            .padding(.top, 6)
            .opacity(hovering ? 1 : 0)
        }
        .padding(.horizontal, 6)
        .frame(height: rowHeight, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(hovering ? Color.primary.opacity(0.05) : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu {
            Button("删除", role: .destructive, action: onDelete)
        }
    }
}

struct GoalCard: View {
    let goal: Goal
    let onProgress: (Double) -> Void
    let onDelete: () -> Void

    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(goal.title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .textSelection(.enabled)
                    .help(goal.title)
                Spacer(minLength: 4)
                if let badge {
                    Text(badge.text)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(badge.color)
                        .lineLimit(1)
                        .fixedSize()
                }
                if hovering {
                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("删除目标")
                    .accessibilityLabel("删除目标")
                }
            }
            HStack(spacing: 8) {
                Slider(
                    value: Binding(get: { goal.progress }, set: { onProgress($0) }),
                    in: 0...1
                )
                .controlSize(.small)
                .tint(goal.progress >= 1 ? Color.green : Color.accentColor)
                .accessibilityLabel("目标进度")

                Text("\(Int((goal.progress * 100).rounded()))%")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .trailing)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .contextMenu {
            Button("删除", role: .destructive, action: onDelete)
        }
    }

    private var badge: (text: String, color: Color)? {
        guard let deadline = goal.deadline else { return nil }
        let calendar = Calendar.current
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: Date()),
            to: calendar.startOfDay(for: deadline)
        ).day ?? 0
        if days > 1 { return ("剩 \(days) 天", Color.secondary) }
        if days == 1 { return ("明天截止", Color.orange) }
        if days == 0 { return ("今天截止", Color.orange) }
        return ("逾期 \(-days) 天", Color.red)
    }
}

struct RoadmapStageRow: View {
    let stage: RoadmapStage
    let expanded: Bool
    let editingNoteItemID: UUID?
    @Binding var editingNoteText: String
    let onToggleExpand: () -> Void
    let onSetItemDone: (UUID, Bool) -> Void
    let onBeginEditNote: (RoadmapItem) -> Void
    let onCommitNoteEdit: (RoadmapItem) -> Void
    let onCancelNoteEdit: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button(action: onToggleExpand) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: LayoutMetrics.stageRowHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(expanded ? "收起" : "展开")
                Text(stage.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .textSelection(.enabled)
                    .help(stage.title)
                Spacer(minLength: 4)
                Text("\(stage.doneCount)/\(stage.items.count)")
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
                ProgressView(
                    value: stage.items.isEmpty ? 0 : Double(stage.doneCount),
                    total: Double(max(stage.items.count, 1))
                )
                .progressViewStyle(.linear)
                .frame(width: 56)
                .tint(stage.doneCount == stage.items.count && !stage.items.isEmpty ? Color.green : Color.accentColor)
            }
            .frame(height: LayoutMetrics.stageRowHeight)

            if expanded {
                VStack(spacing: 0) {
                    ForEach(stage.items) { item in
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 2) {
                                Button {
                                    onSetItemDone(item.id, !item.isDone)
                                } label: {
                                    Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 13))
                                        .foregroundStyle(item.isDone ? Color.accentColor : Color.secondary)
                                        .frame(width: 26, height: LayoutMetrics.stageItemRowHeight)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help(item.isDone ? "标为未完成" : "标为已完成")
                                Text(item.title)
                                    .font(.system(size: 12.5))
                                    .strikethrough(item.isDone, color: .secondary)
                                    .foregroundStyle(item.isDone ? Color.secondary : Color.primary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .textSelection(.enabled)
                                    .help(item.title)
                                Spacer(minLength: 4)
                                Button {
                                    onBeginEditNote(item)
                                } label: {
                                    Image(systemName: "pencil")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 22, height: LayoutMetrics.stageItemRowHeight)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help("编辑验收标准/备注")
                            }
                            .padding(.leading, 6)
                            .padding(.trailing, 2)
                            .frame(height: LayoutMetrics.stageItemRowHeight)
                            .contextMenu {
                                Button("编辑备注") { onBeginEditNote(item) }
                            }
                            if editingNoteItemID == item.id {
                                noteEditor(item)
                            } else if let note = item.note, !note.isEmpty {
                                Text(note)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .truncationMode(.tail)
                                    .textSelection(.enabled)
                                    .padding(.leading, 34)
                                    .padding(.trailing, 8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .frame(height: LayoutMetrics.stageItemNoteHeight, alignment: .topLeading)
                            }
                        }
                    }
                }
            }
        }
    }

    private func noteEditor(_ item: RoadmapItem) -> some View {
        VStack(spacing: 6) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $editingNoteText)
                    .font(.system(size: 11))
                    .scrollContentBackground(.hidden)
                if editingNoteText.isEmpty {
                    Text("验收标准 / 备注…")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 5)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
            }
            .frame(height: 44)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(Color.secondary.opacity(0.25))
            )
            HStack(spacing: 6) {
                Spacer()
                Button("取消") { onCancelNoteEdit() }
                    .controlSize(.small)
                Button("保存") { onCommitNoteEdit(item) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            .frame(height: 22)
        }
        .padding(.leading, 28)
        .padding(.trailing, 8)
        .padding(.bottom, 6)
    }
}
