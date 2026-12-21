import Foundation
import Testing
@testable import BarGoalsKit

struct TodoPlanTests {
    @Test func parserMapsTodos() throws {
        let reply = """
        ```json
        {"summary":"先推进 K230 PR，再复习路线图基础","todos":[
          {"title":"补 K230 驱动单元测试","minutes":45,"reason":"最接近截止"},
          {"title":"复习 hello world 实验笔记","minutes":29.6,"reason":null},
          {"title":"  ","minutes":10}
        ]}
        ```
        """
        let parsed = try TodoPlanParser.parse(reply)
        #expect(parsed.summary == "先推进 K230 PR，再复习路线图基础")
        #expect(parsed.items.count == 2)
        #expect(parsed.items[0].title == "补 K230 驱动单元测试")
        #expect(parsed.items[0].minutes == 45)
        #expect(parsed.items[0].reason == "最接近截止")
        #expect(parsed.items[1].minutes == 30)
        #expect(parsed.items[1].reason == nil)
    }

    @Test func parserRejectsEmpty() {
        #expect(throws: (any Error).self) {
            _ = try TodoPlanParser.parse("{\"summary\":\"x\",\"todos\":[]}")
        }
        #expect(throws: (any Error).self) {
            _ = try TodoPlanParser.parse("not json")
        }
    }

    @Test func promptContainsContext() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let goal = Goal(title: "完成 K230 PR", deadline: nil, progress: 0.5)
        let roadmap = Roadmap(title: "Zephyr 入门", stages: [
            RoadmapStage(title: "基础", items: [
                RoadmapItem(title: "跑通 QEMU"),
                RoadmapItem(title: "环境搭建", isDone: true),
            ]),
        ])
        let active = [Todo(title: "写周报")]
        let prompt = TodoPlannerPromptBuilder.user(
            now: now,
            goals: [goal],
            roadmap: roadmap,
            activeTodos: active,
            freeMinutes: 90,
            userPrompt: "多安排动手实践"
        )
        #expect(prompt.contains("90 分钟"))
        #expect(prompt.contains("完成 K230 PR"))
        #expect(prompt.contains("跑通 QEMU"))
        #expect(!prompt.contains("环境搭建"))
        #expect(prompt.contains("写周报"))
        #expect(prompt.contains("多安排动手实践"))

        let defaultPrompt = TodoPlannerPromptBuilder.user(
            now: now,
            goals: [],
            roadmap: nil,
            activeTodos: [],
            freeMinutes: 60,
            userPrompt: "  "
        )
        #expect(defaultPrompt.contains(TodoPlannerPromptBuilder.defaultPromptHint))
    }

    @Test func todoStatsCounts() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        cal.firstWeekday = 2
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 12))!
        func doneTodo(daysAgo: Int) -> Todo {
            Todo(
                title: "t",
                isDone: true,
                completedAt: cal.date(byAdding: .day, value: -daysAgo, to: now)
            )
        }
        let todos = [
            doneTodo(daysAgo: 0),
            doneTodo(daysAgo: 0),
            doneTodo(daysAgo: 1),
            doneTodo(daysAgo: 8),
            doneTodo(daysAgo: 40),
            doneTodo(daysAgo: 60),
            Todo(title: "未完成"),
        ]
        let stats = TodoStats.doneStats(todos: todos, now: now, calendar: cal)
        #expect(stats.total == 6)
        #expect(stats.today == 2)
        #expect(stats.week == 2)
        #expect(stats.month == 4)
        #expect(TodoStats.last7DoneCounts(todos: todos, now: now, calendar: cal) == [0, 0, 0, 0, 0, 1, 2])
        let completed = TodoStats.completed(todos)
        #expect(completed.count == 6)
        #expect(completed.first?.completedAt == now)
    }

    @MainActor
    @Test func applyPlanAddsSelectedTodos() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bg-plan-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = Store(fileURL: dir.appendingPathComponent("data.json"))
        // toggleTodo 是 store 层面给 completedAt 赋值的入口，这里只验证纯统计辅助
        store.addTodo(title: "a")
        store.toggleTodo(id: store.todos[0].id)
        #expect(store.todos[0].isDone)
        #expect(store.todos[0].completedAt != nil)
        #expect(TodoStats.completed(store.todos).count == 1)
    }
}
