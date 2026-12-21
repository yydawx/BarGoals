import Foundation
import Testing
@testable import BarGoalsKit

@MainActor
struct StoreTests {
    private func withTempDir(_ body: (URL, URL) throws -> Void) rethrows {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("BarGoalsTests-\(UUID().uuidString)")
        let fileURL = dir.appendingPathComponent("data.json")
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir, fileURL)
    }

    @Test func addTodoIgnoresEmptyAndTrims() {
        withTempDir { _, fileURL in
            let store = Store(fileURL: fileURL)
            store.addTodo(title: "   ")
            store.addTodo(title: "  写周报 ")
            #expect(store.todos.map(\.title) == ["写周报"])
            #expect(store.remainingCount == 1)
        }
    }

    @Test func toggleSetsAndClearsCompletedAt() {
        withTempDir { _, fileURL in
            var clock = Date(timeIntervalSince1970: 1_800_000_000)
            let store = Store(fileURL: fileURL, now: { clock })
            store.addTodo(title: "a")
            let id = store.todos[0].id

            clock = clock.addingTimeInterval(60)
            store.toggleTodo(id: id)
            #expect(store.todos[0].isDone)
            #expect(store.todos[0].completedAt == clock)
            #expect(store.remainingCount == 0)

            store.toggleTodo(id: id)
            #expect(!store.todos[0].isDone)
            #expect(store.todos[0].completedAt == nil)
        }
    }

    @Test func deleteTodo() {
        withTempDir { _, fileURL in
            let store = Store(fileURL: fileURL)
            store.addTodo(title: "a")
            store.addTodo(title: "b")
            store.deleteTodo(id: store.todos[0].id)
            #expect(store.todos.map(\.title) == ["b"])
        }
    }

    @Test func todoGroupsCarryOverAndDoneToday() {
        withTempDir { _, fileURL in
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "UTC")!
            let day1 = Date(timeIntervalSince1970: 1_800_000_000)
            var clock = day1
            let store = Store(fileURL: fileURL, calendar: calendar, now: { clock })

            store.addTodo(title: "昨天没做完")
            store.addTodo(title: "昨天做完了")
            store.toggleTodo(id: store.todos[1].id)

            clock = clock.addingTimeInterval(24 * 3600)
            store.addTodo(title: "今天新加")

            var groups = store.todoGroups()
            #expect(groups.active.map(\.title) == ["昨天没做完", "今天新加"])
            #expect(groups.doneToday.isEmpty)

            store.toggleTodo(id: store.todos[2].id)
            groups = store.todoGroups()
            #expect(groups.active.map(\.title) == ["昨天没做完"])
            #expect(groups.doneToday.map(\.title) == ["今天新加"])
        }
    }

    @Test func goalsSortedByDeadlineWithNilLast() {
        withTempDir { _, fileURL in
            let store = Store(fileURL: fileURL)
            store.addGoal(title: "无期限", deadline: nil)
            store.addGoal(title: "晚", deadline: Date(timeIntervalSince1970: 2000))
            store.addGoal(title: "早", deadline: Date(timeIntervalSince1970: 1000))
            #expect(store.sortedGoals().map(\.title) == ["早", "晚", "无期限"])
        }
    }

    @Test func setGoalProgressClamps() {
        withTempDir { _, fileURL in
            let store = Store(fileURL: fileURL)
            store.addGoal(title: "g", deadline: nil)
            let id = store.goals[0].id

            store.setGoalProgress(id: id, progress: 1.7)
            #expect(store.goals[0].progress == 1.0)
            store.setGoalProgress(id: id, progress: -0.2)
            #expect(store.goals[0].progress == 0.0)
            store.setGoalProgress(id: id, progress: 0.35)
            #expect(store.goals[0].progress == 0.35)
        }
    }

    @Test func deleteGoal() {
        withTempDir { _, fileURL in
            let store = Store(fileURL: fileURL)
            store.addGoal(title: "g", deadline: nil)
            store.deleteGoal(id: store.goals[0].id)
            #expect(store.goals.isEmpty)
        }
    }

    @Test func persistenceRoundTrip() {
        withTempDir { _, fileURL in
            let fixed = Date(timeIntervalSince1970: 1_800_000_000)
            let store = Store(fileURL: fileURL, now: { fixed })
            store.addTodo(title: "写周报")
            store.addTodo(title: "跑步")
            store.toggleTodo(id: store.todos[1].id)
            store.addGoal(title: "过科三", deadline: Date(timeIntervalSince1970: 1_800_500_000))
            store.setGoalProgress(id: store.goals[0].id, progress: 0.5)

            let reloaded = Store(fileURL: fileURL, now: { fixed })
            #expect(reloaded.todos == store.todos)
            #expect(reloaded.goals == store.goals)
        }
    }

    @Test func corruptFileIsBackedUpAndStartsEmpty() throws {
        try withTempDir { dir, fileURL in
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data("not json".utf8).write(to: fileURL)

            let store = Store(fileURL: fileURL)
            #expect(store.todos.isEmpty)
            #expect(store.goals.isEmpty)

            let files = try FileManager.default.contentsOfDirectory(atPath: dir.path)
            #expect(files.contains { $0.hasPrefix("data.corrupt-") })
            #expect(!FileManager.default.fileExists(atPath: fileURL.path))
        }
    }
}
