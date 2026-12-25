import Foundation
import Testing
@testable import BarGoalsKit

@MainActor
struct BatchActionTests {
    private func makeTempDir() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bg-batch-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func progress(for title: String, in store: Store) -> Double? {
        store.goals.first { $0.title == title }?.progress
    }

    @Test func storePerformBatchWritesOnceAtEnd() throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("data.json")
        let store = Store(fileURL: file)
        store.addGoal(title: "G1", deadline: nil)
        store.addGoal(title: "G2", deadline: nil)
        let g1 = try #require(store.goals.first { $0.title == "G1" }?.id)
        let g2 = try #require(store.goals.first { $0.title == "G2" }?.id)

        store.performBatch {
            store.setGoalProgress(id: g1, progress: 0.4)
            store.setGoalProgress(id: g2, progress: 0.7)
            // 批处理中磁盘文件还没被重写
            let disk = (try? Data(contentsOf: file)) ?? Data()
            let reloaded = try? JSONDecoder().decode(SnapshotProbe.self, from: disk)
            #expect(reloaded?.goals.first { $0.title == "G1" }?.progress != 0.4)
        }

        let after = Store(fileURL: file).goals
        #expect(after.first { $0.title == "G1" }?.progress == 0.4)
        #expect(after.first { $0.title == "G2" }?.progress == 0.7)
    }

    private struct SnapshotProbe: Codable {
        struct G: Codable { var title: String; var progress: Double }
        var goals: [G]
    }

    @Test func applyAllAssistantActionsOnlyTouchesThatTurn() throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = Store(fileURL: dir.appendingPathComponent("data.json"))
        store.addGoal(title: "G1", deadline: nil)
        store.addGoal(title: "G2", deadline: nil)

        var ignored = AssistantAction(kind: "set_goal_progress", goal: "G2", progress: 0.2)
        ignored.ignored = true
        var alreadyApplied = AssistantAction(kind: "set_goal_progress", goal: "G1", progress: 0.95)
        alreadyApplied.applied = true

        let m1 = AssistantMessage(
            role: "assistant",
            content: "第一轮",
            actions: [
                AssistantAction(kind: "set_goal_progress", goal: "G1", progress: 0.6),
                ignored,
                alreadyApplied,
            ]
        )
        let m2 = AssistantMessage(
            role: "assistant",
            content: "第二轮",
            actions: [AssistantAction(kind: "set_goal_progress", goal: "G2", progress: 0.3)]
        )
        let m3 = AssistantMessage(
            role: "assistant",
            content: "第三轮（含一项找不到目标）",
            actions: [
                AssistantAction(kind: "set_goal_progress", goal: "不存在的目标", progress: 0.5),
                AssistantAction(kind: "set_goal_progress", goal: "G1", progress: 0.35),
            ]
        )
        let chatFile = dir.appendingPathComponent("assistant.json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode([m1, m2, m3]).write(to: chatFile)

        let coordinator = InspectionCoordinator(
            store: store,
            reportStore: ReportStore(dir: dir.appendingPathComponent("reports")),
            config: AppConfig(),
            state: RuntimeState(),
            chatFileURL: chatFile
        )
        #expect(coordinator.assistantMessages.count == 3)
        #expect(coordinator.assistantMessages[0].pendingActions.count == 1)

        coordinator.applyAllAssistantActions(messageID: m1.id)
        #expect(progress(for: "G1", in: store) == 0.6)
        #expect(progress(for: "G2", in: store) == 0, "已忽略的建议和别的轮次都不应被应用")
        let afterM1 = coordinator.assistantMessages[0].actions ?? []
        #expect(afterM1[0].applied == true)
        #expect(afterM1[1].applied != true && afterM1[1].ignored == true)
        #expect(afterM1[2].applied == true)
        #expect(coordinator.assistantMessages[1].pendingActions.count == 1)
        #expect(coordinator.assistantError == nil)

        // 落盘校验
        let saved = try JSONDecoder.iso.decode([AssistantMessage].self, from: Data(contentsOf: chatFile))
        #expect(saved[0].actions?.first?.applied == true)
        #expect(saved[1].pendingActions.count == 1)

        // 第二轮单独一键应用
        coordinator.applyAllAssistantActions(messageID: m2.id)
        #expect(progress(for: "G2", in: store) == 0.3)

        // 含失败项时其余照常应用并提示
        coordinator.applyAllAssistantActions(messageID: m3.id)
        #expect(progress(for: "G1", in: store) == 0.35)
        #expect(coordinator.assistantMessages[2].pendingActions.count == 1, "失败的项保持未处理")
        #expect(coordinator.assistantError != nil)

        // 不存在的消息 ID 不报错、不改数据
        coordinator.applyAllAssistantActions(messageID: UUID())
        #expect(progress(for: "G1", in: store) == 0.35)
    }

    @Test func applyAllChatActionsOnlyTouchesThatTurn() throws {
        let dir = makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = Store(fileURL: dir.appendingPathComponent("data.json"))
        store.addGoal(title: "G1", deadline: nil)
        store.addGoal(title: "G2", deadline: nil)

        let reportStore = ReportStore(dir: dir.appendingPathComponent("reports"))
        var ignoredInC1 = AssistantAction(kind: "set_goal_progress", goal: "G2", progress: 0.4)
        ignoredInC1.ignored = true
        let c1 = ChatMessage(
            role: "assistant",
            content: "报告对话第一轮",
            actions: [
                AssistantAction(kind: "set_goal_progress", goal: "G1", progress: 0.5),
                ignoredInC1,
            ]
        )
        let c2 = ChatMessage(
            role: "assistant",
            content: "报告对话第二轮",
            actions: [AssistantAction(kind: "set_goal_progress", goal: "G2", progress: 0.8)]
        )
        let report = InspectionReport(
            summary: "s", grade: "A", learningComment: "ok",
            chatHistory: [
                ChatMessage(role: "user", content: "看看"),
                c1,
                ChatMessage(role: "user", content: "继续"),
                c2,
            ]
        )
        try reportStore.save(report)
        let coordinator = InspectionCoordinator(
            store: store,
            reportStore: reportStore,
            config: AppConfig(),
            state: RuntimeState(),
            chatFileURL: dir.appendingPathComponent("assistant.json")
        )
        coordinator.applyAllChatActions(messageID: c1.id)

        #expect(progress(for: "G1", in: store) == 0.5)
        #expect(progress(for: "G2", in: store) == 0, "本轮已忽略的、以及下一轮的建议都不能被混进来")
        #expect(coordinator.latestReport?.chatHistory?[1].pendingActions.isEmpty == true)
        #expect(coordinator.latestReport?.chatHistory?[3].pendingActions.count == 1)
        #expect(coordinator.chatError == nil)

        let persisted = reportStore.all().first { $0.id == report.id }
        #expect(persisted?.chatHistory?[1].actions?.first?.applied == true)
        #expect(persisted?.chatHistory?[1].actions?.last?.ignored == true)

        // 幂等：再点一次不会重复应用
        coordinator.applyAllChatActions(messageID: c2.id)
        #expect(progress(for: "G2", in: store) == 0.8)
        let before = progress(for: "G2", in: store)
        coordinator.applyAllChatActions(messageID: c2.id)
        #expect(progress(for: "G2", in: store) == before)
    }

}

private extension JSONDecoder {
    static var iso: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
