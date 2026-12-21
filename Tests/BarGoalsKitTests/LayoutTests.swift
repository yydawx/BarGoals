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
}
