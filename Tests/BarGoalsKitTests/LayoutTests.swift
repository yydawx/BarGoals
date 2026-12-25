import Foundation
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

    @Test func chatTextSplitsLongMessagesIntoSameContentChunks() {
        #expect(ChatText.chunks(["a", "b"]) == ["a\nb"])
        let lines = (1...25).map { "line \($0)" }
        let chunks = ChatText.chunks(lines)
        #expect(chunks.count == 3)
        #expect(chunks[0].components(separatedBy: "\n").count == ChatText.linesPerChunk)
        #expect(chunks[2].components(separatedBy: "\n").count == 1)
        #expect(chunks.joined(separator: "\n") == lines.joined(separator: "\n"))
    }
}
