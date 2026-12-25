import Foundation
import AppKit
import Testing
@testable import BarGoalsKit

struct AssistantTests {
    @Test func parserParsesReplyAndActions() throws {
        let reply = """
        {"reply":"好的，已给出修改建议。","actions":[
          {"type":"set_goal_progress","goal":"完成 K230 PR","progress":"70%"},
          {"type":"set_goal_deadline","goal":"通过科目三","deadline":"2027-01-20"},
          {"type":"add_goal","title":"新目标","deadline":null},
          {"type":"set_item_done","stage":"阶段一","item":"环境搭建","done":"true"},
          {"type":"set_item_note","stage":"阶段一","item":"建立 EdgeComputeLab","note":"验收标准：X"},
          {"type":"add_item","stage":"阶段一","item":"新条目","note":"n"},
          {"type":"delete_item","stage":"阶段一","item":"旧条目"},
          {"type":"unknown_kind","goal":"x"}
        ]}
        """
        let parsed = try AssistantParser.parse(reply)
        #expect(parsed.reply == "好的，已给出修改建议。")
        #expect(parsed.actions.count == 7)
        #expect(parsed.actions[0].kind == "set_goal_progress")
        #expect(parsed.actions[0].progress == 0.7)
        #expect(parsed.actions[1].deadline == "2027-01-20")
        #expect(parsed.actions[2].title == "新目标")
        #expect(parsed.actions[3].done == true)
        #expect(parsed.actions[4].note == "验收标准：X")
        #expect(parsed.actions[6].kind == "delete_item")
    }

    @Test func parserAcceptsAliases() throws {
        let reply = """
        ```json
        {"message":"好的","changes":[{"action":"update_progress","goal":"g1","progress":0.5}]}
        ```
        """
        let parsed = try AssistantParser.parse(reply)
        #expect(parsed.reply == "好的")
        #expect(parsed.actions.count == 1)
        #expect(parsed.actions[0].kind == "set_goal_progress")
        #expect(parsed.actions[0].progress == 0.5)
    }

    @Test func systemPromptsDistinguishDiscussionFromCommands() {
        #expect(AssistantPromptBuilder.system.contains("商量"))
        #expect(AssistantPromptBuilder.system.contains("命令"))
        #expect(ChatPromptBuilder.system.contains("商量"))
        #expect(ChatPromptBuilder.system.contains("命令"))
    }

    @Test func parserRejectsGarbage() {
        #expect(throws: (any Error).self) {
            _ = try AssistantParser.parse("not json")
        }
    }

    @Test func promptContainsContext() {
        let goal = Goal(title: "完成 K230 PR", deadline: nil, progress: 0.5)
        let item = RoadmapItem(title: "建立 EdgeComputeLab", note: "验收标准：集成 Google Benchmark")
        let roadmap = Roadmap(title: "R", stages: [RoadmapStage(title: "阶段一", items: [item])])
        let history = [AssistantMessage(role: "user", content: "把进度改成 70%")]
        let prompt = AssistantPromptBuilder.user(
            goals: [goal],
            roadmap: roadmap,
            todos: [Todo(title: "写周报")],
            profile: "中北大学软件工程 2024 级，晚上学习",
            history: history
        )
        #expect(prompt.contains("完成 K230 PR | 无 | 50%"))
        #expect(prompt.contains("建立 EdgeComputeLab"))
        #expect(prompt.contains("验收标准：集成 Google Benchmark"))
        #expect(prompt.contains("写周报"))
        #expect(prompt.contains("把进度改成 70%"))
        #expect(prompt.contains("set_item_note"))
        #expect(prompt.contains("中北大学软件工程 2024 级"))
    }

    @Test func parserParsesProfileField() throws {
        let reply = """
        {"reply":"记住了。","actions":[],"profile":"# 用户档案：中北大学软件工程 2024 级；晚上通常有 2 小时空闲"}
        """
        let parsed = try AssistantParser.parse(reply)
        #expect(parsed.reply == "记住了。")
        #expect(parsed.profile?.contains("中北大学") == true)
        #expect(parsed.actions.isEmpty)
    }

    @Test func parserAllowsReplyWithoutProfile() throws {
        let parsed = try AssistantParser.parse("{\"reply\":\"你好\",\"actions\":[]}")
        #expect(parsed.profile == nil)
    }

    @Test func clipboardImageReadsPNGAndFileURL() throws {
        let pb = NSPasteboard.withUniqueName()
        pb.clearContents()
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x01])
        pb.setData(png, forType: .png)
        let fromData = ClipboardImage.read(from: pb)
        #expect(fromData?.data == png)
        #expect(fromData?.mime == "image/png")

        // 复制的图片文件（file URL）
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bg-clip-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("shot.jpg")
        try Data([0xFF, 0xD8, 0xFF, 0xE0]).write(to: file)
        pb.clearContents()
        pb.writeObjects([file as NSURL])
        let fromFile = ClipboardImage.read(from: pb)
        #expect(fromFile?.name == "shot.jpg")
        #expect(fromFile?.mime == "image/jpeg")
    }

    @Test func chatPromptIncludesLastTenReportsWithTimes() {
        var reports: [InspectionReport] = []
        for i in 0..<12 {
            reports.append(InspectionReport(
                createdAt: Date(timeIntervalSince1970: 1_800_000_000 + Double(i) * 3600),
                summary: "巡检摘要S\(i)E",
                grade: "B",
                learningComment: "评语-\(i)"
            ))
        }
        let ordered = Array(reports.reversed()) // 新→旧：11 最新
        let prompt = ChatPromptBuilder.user(
            report: ordered[0],
            goals: [],
            roadmap: nil,
            history: [],
            recentReports: ordered
        )
        #expect(prompt.contains("巡检摘要S11E"))
        #expect(prompt.contains("巡检摘要S2E"))
        #expect(!prompt.contains("巡检摘要S1E"))
        #expect(!prompt.contains("巡检摘要S0E"))
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        #expect(prompt.contains("巡检 " + df.string(from: ordered[1].createdAt)))
    }

    @Test func assistantPromptIncludesLastTenReportsWithTimes() {
        var reports: [InspectionReport] = []
        for i in 0..<12 {
            reports.append(InspectionReport(
                createdAt: Date(timeIntervalSince1970: 1_800_000_000 + Double(i) * 3600),
                summary: "巡检摘要S\(i)E",
                grade: "A",
                learningComment: "评语-\(i)"
            ))
        }
        let ordered = Array(reports.reversed())
        let prompt = AssistantPromptBuilder.user(
            goals: [],
            roadmap: nil,
            todos: [],
            profile: "",
            reports: ordered,
            history: []
        )
        #expect(prompt.contains("巡检摘要S11E"))
        #expect(prompt.contains("巡检摘要S2E"))
        #expect(!prompt.contains("巡检摘要S1E"))
        #expect(!prompt.contains("巡检摘要S0E"))
        #expect(prompt.contains("最近巡检记录"))
    }

    @MainActor
    @Test func storeRoadmapEdits() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bg-ast-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = Store(fileURL: dir.appendingPathComponent("data.json"))

        store.addGoal(title: "G1", deadline: nil)
        let goalID = store.goals[0].id
        store.setGoalDeadline(id: goalID, deadline: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(store.goals[0].deadline != nil)
        store.setGoalDeadline(id: goalID, deadline: nil)
        #expect(store.goals[0].deadline == nil)

        store.addRoadmapItem(stageTitle: "阶段一", title: "条目A", note: "备注A")
        let stageID = store.roadmap!.stages[0].id
        let itemID = store.roadmap!.stages[0].items[0].id
        store.setRoadmapItemNote(id: itemID, note: "新备注")
        #expect(store.roadmap?.stages[0].items[0].note == "新备注")
        store.setRoadmapItemNote(id: itemID, note: "   ")
        #expect(store.roadmap?.stages[0].items[0].note == nil)
        store.addRoadmapItem(stageTitle: "阶段一", title: "条目B")
        #expect(store.roadmap?.stages[0].items.count == 2)
        store.deleteRoadmapItem(id: store.roadmap!.stages[0].items[1].id)
        #expect(store.roadmap?.stages[0].items.count == 1)
        #expect(store.roadmap?.stages[0].id == stageID)
    }
}
