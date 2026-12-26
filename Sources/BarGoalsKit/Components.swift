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

struct ChatText: NSViewRepresentable {
    var text: String
    var font: NSFont = .systemFont(ofSize: 12.5)

    final class Coordinator {
        var text = ""
        var font = NSFont.systemFont(ofSize: 12.5)
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer()

        init() {
            container.lineFragmentPadding = 0
            container.lineBreakMode = .byWordWrapping
            layout.addTextContainer(container)
            storage.addLayoutManager(layout)
        }

        func layoutAtWidth(_ width: CGFloat, text: String, font: NSFont) -> CGSize {
            if self.text != text || self.font != font {
                storage.setAttributedString(Self.makeAttributedString(text: text, font: font))
                self.text = text
                self.font = font
            }
            container.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
            layout.ensureLayout(for: container)
            return layout.usedRect(for: container).size
        }

        static func makeAttributedString(text: String, font: NSFont) -> NSAttributedString {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byWordWrapping
            paragraph.alignment = .left
            return NSAttributedString(string: text, attributes: [
                .font: font,
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: paragraph,
            ])
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSTextView {
        let view = NSTextView(frame: .zero)
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.drawsBackground = false
        view.usesFontPanel = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isAutomaticDataDetectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.textContainerInset = .zero
        view.autoresizingMask = []
        if let container = view.textContainer {
            container.lineFragmentPadding = 0
            container.lineBreakMode = .byWordWrapping
            container.widthTracksTextView = true
            container.containerSize = NSSize(width: 300, height: CGFloat.greatestFiniteMagnitude)
        }
        view.minSize = NSSize(width: 0, height: 0)
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        applyText(to: view)
        return view
    }

    func updateNSView(_ view: NSTextView, context: Context) {
        applyText(to: view)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextView, context: Context) -> CGSize? {
        let fallback = nsView.frame.width > 0 ? nsView.frame.width : 300
        let proposedWidth = proposal.width ?? fallback
        guard proposedWidth.isFinite, proposedWidth > 1 else { return nil }
        let coord = context.coordinator
        let used = coord.layoutAtWidth(proposedWidth, text: text, font: font)
        let width = min(proposedWidth, ceil(used.width))
        let height: CGFloat
        if width < proposedWidth - 1 {
            height = ceil(coord.layoutAtWidth(width, text: text, font: font).height)
        } else {
            height = ceil(used.height)
        }
        return CGSize(width: width, height: height)
    }

    private func applyText(to view: NSTextView) {
        if view.textStorage?.string != text || view.font != font {
            view.textStorage?.setAttributedString(
                Coordinator.makeAttributedString(text: text, font: font)
            )
            view.font = font
            view.textColor = .labelColor
        }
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
    @State private var dragProgress: Double?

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
                    value: Binding(
                        get: { dragProgress ?? goal.progress },
                        set: { dragProgress = $0 }
                    ),
                    in: 0...1,
                    step: 0.05,
                    onEditingChanged: { editing in
                        if !editing, let value = dragProgress {
                            onProgress(value)
                            dragProgress = nil
                        }
                    }
                )
                .controlSize(.small)
                .tint(goal.progress >= 1 ? Color.green : Color.accentColor)
                .accessibilityLabel("目标进度")

                Text("\(Int(((dragProgress ?? goal.progress) * 100).rounded()))%")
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

@MainActor
enum ChatThumbs {
    private static let cache = NSCache<NSString, NSImage>()

    static func image(named file: String, in dir: URL) -> NSImage? {
        let key = (dir.path as NSString).appendingPathComponent(file) as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let full = NSImage(contentsOf: dir.appendingPathComponent(file)),
              let data = full.tiffRepresentation,
              let rep = NSBitmapImageRep(data: data),
              let thumbRep = downscaled(rep, maxPixel: 420) else { return nil }
        let thumb = NSImage(size: NSSize(width: thumbRep.pixelsWide, height: thumbRep.pixelsHigh))
        thumb.addRepresentation(thumbRep)
        cache.setObject(thumb, forKey: key)
        return thumb
    }

    private static func downscaled(_ rep: NSBitmapImageRep, maxPixel: CGFloat) -> NSBitmapImageRep? {
        let w = CGFloat(rep.pixelsWide)
        let h = CGFloat(rep.pixelsHigh)
        guard w > 0, h > 0 else { return nil }
        let scale = min(1.0, maxPixel / max(w, h))
        let target = NSSize(width: max(1, (w * scale).rounded()), height: max(1, (h * scale).rounded()))
        let out = NSImage(size: target)
        out.lockFocus()
        rep.draw(in: NSRect(origin: .zero, size: target))
        out.unlockFocus()
        guard let tiff = out.tiffRepresentation else { return nil }
        return NSBitmapImageRep(data: tiff)
    }
}
