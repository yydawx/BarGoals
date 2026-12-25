import Foundation
import AppKit
import SwiftUI
import Testing
@testable import BarGoalsKit

@MainActor
struct LayoutTests {
    @Test func todoRowHeightGrowsForLongTitles() {
        let short = Todo(title: "写周报")
        let long = Todo(title: String(repeating: "很长的待办标题内容", count: 8))
        #expect(TodoRow.height(for: short, carryLabel: nil, base: LayoutMetrics.todoRowHeight) == LayoutMetrics.todoRowHeight)
        #expect(TodoRow.height(for: long, carryLabel: nil, base: LayoutMetrics.todoRowHeight) > LayoutMetrics.todoRowHeight)
        #expect(
            TodoRow.height(for: long, carryLabel: "昨天", base: LayoutMetrics.todoRowHeight)
                >= TodoRow.height(for: long, carryLabel: nil, base: LayoutMetrics.todoRowHeight)
        )
    }

    @Test func chatTextLaysOutManyLineMessagesFastAndSelectable() {
        let text = (0..<400).map { "[ ] 条目 \($0)：阅读 InfiniTensor 训练营课程路线图并完成练习" }.joined(separator: "\n")
        let host = NSHostingView(rootView: ChatText(text: text).frame(width: 270))
        host.frame = NSRect(x: 0, y: 0, width: 270, height: 10)
        let start = Date()
        let size = host.fittingSize
        let elapsed = Date().timeIntervalSince(start)
        #expect(size.height > 3000)
        #expect(elapsed < 1.0)
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()

        func findTextView(_ view: NSView) -> NSTextView? {
            if let tv = view as? NSTextView { return tv }
            for sub in view.subviews {
                if let found = findTextView(sub) { return found }
            }
            return nil
        }
        guard let textView = findTextView(host) else {
            Issue.record("expected an NSTextView")
            return
        }
        #expect(textView.isSelectable)
        #expect(!textView.isEditable)
        #expect(textView.string == text)
    }
}
