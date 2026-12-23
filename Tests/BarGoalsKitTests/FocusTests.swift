import Foundation
import Testing
@testable import BarGoalsKit

@MainActor
struct FocusTests {
    private func tempFileURL(_ name: String) -> (dir: URL, fileURL: URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bg-focus-\(name)-\(UUID().uuidString)")
        return (dir, dir.appendingPathComponent("data.json"))
    }

    @Test func startStopCreatesSessionAndPersists() {
        let (dir, fileURL) = tempFileURL("session")
        defer { try? FileManager.default.removeItem(at: dir) }
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var clock = t0
        let store = Store(fileURL: fileURL, now: { clock })

        store.startFocus()
        #expect(store.focusStart == t0)
        clock = t0.addingTimeInterval(60)
        store.startFocus() // 已在计时中，忽略
        #expect(store.focusStart == t0)

        clock = t0.addingTimeInterval(25 * 60)
        let session = store.stopFocus()
        #expect(session != nil)
        #expect(store.focusStart == nil)
        #expect(store.focusSessions.count == 1)
        #expect(store.focusSessions[0].endedAt == clock)
        #expect(store.focusSessions[0].duration == 25 * 60)
        #expect(store.focusSessions[0].startedAt == t0)
        #expect(store.stopFocus() == nil)

        let reloaded = Store(fileURL: fileURL, now: { clock })
        #expect(reloaded.focusSessions == store.focusSessions)
        #expect(reloaded.focusStart == nil)
    }

    @Test func runningStatePersistsAcrossReload() {
        let (dir, fileURL) = tempFileURL("running")
        defer { try? FileManager.default.removeItem(at: dir) }
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let store = Store(fileURL: fileURL, now: { t0 })
        store.startFocus()

        let reloaded = Store(fileURL: fileURL, now: { t0 })
        #expect(reloaded.focusStart == t0)
    }

    @Test func editTimesAndDelete() {
        let (dir, fileURL) = tempFileURL("edit")
        defer { try? FileManager.default.removeItem(at: dir) }
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var clock = t0
        let store = Store(fileURL: fileURL, now: { clock })
        store.startFocus()
        // 忘记关，跑了 3 小时
        clock = t0.addingTimeInterval(3 * 3600)
        store.stopFocus()
        #expect(store.focusSessions[0].duration == 3 * 3600)

        let id = store.focusSessions[0].id
        // 改成实际起止：25 分 30 秒
        let newEnd = t0.addingTimeInterval(25 * 60 + 30)
        store.updateFocusSession(id: id, endedAt: newEnd, duration: 25 * 60 + 30)
        #expect(store.focusSessions[0].duration == 25 * 60 + 30)
        #expect(store.focusSessions[0].startedAt == t0)
        #expect(store.focusSessions[0].endedAt == newEnd)

        // 只改结束时间：开始时间由结束时间 − 持续时长算出
        let laterEnd = t0.addingTimeInterval(40 * 60)
        store.updateFocusSession(id: id, endedAt: laterEnd, duration: 25 * 60 + 30)
        #expect(store.focusSessions[0].startedAt == laterEnd.addingTimeInterval(-(25 * 60 + 30)))

        // 负时长夹到 0：开始时间 = 结束时间
        store.updateFocusSession(id: id, endedAt: t0.addingTimeInterval(10 * 60), duration: -60)
        #expect(store.focusSessions[0].duration == 0)
        #expect(store.focusSessions[0].startedAt == t0.addingTimeInterval(10 * 60))

        store.deleteFocusSession(id: id)
        #expect(store.focusSessions.isEmpty)
    }

    @Test func pauseFreezesElapsedAndSessionRecordsEndAndDuration() {
        let (dir, fileURL) = tempFileURL("pause")
        defer { try? FileManager.default.removeItem(at: dir) }
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var clock = t0
        let store = Store(fileURL: fileURL, now: { clock })

        store.pauseFocus()
        #expect(store.focusStart == nil)
        #expect(!store.isFocusPaused)

        store.startFocus()
        #expect(store.isFocusRunning)
        clock = t0.addingTimeInterval(10 * 60)
        store.pauseFocus()
        #expect(store.isFocusPaused)
        #expect(!store.isFocusRunning)

        clock = t0.addingTimeInterval(25 * 60)
        #expect(store.focusElapsed() == 10 * 60)
        store.pauseFocus()
        store.startFocus()
        #expect(store.isFocusPaused)

        store.resumeFocus()
        #expect(store.isFocusRunning)
        clock = t0.addingTimeInterval(30 * 60)
        #expect(store.focusElapsed() == 15 * 60)

        clock = t0.addingTimeInterval(35 * 60)
        let session = store.stopFocus()
        #expect(session?.endedAt == t0.addingTimeInterval(35 * 60))
        #expect(session?.duration == TimeInterval(20 * 60))
        // 开始时间 = 结束时间 − 持续时长，暂停的 15 分钟被自然压缩掉
        #expect(session?.startedAt == t0.addingTimeInterval(15 * 60))
        #expect(store.focusStart == nil)
        #expect(store.focusPausedElapsed == nil)
        #expect(store.focusElapsed() == 0)

        let reloaded = Store(fileURL: fileURL, now: { clock })
        #expect(reloaded.focusSessions == store.focusSessions)
        #expect(reloaded.focusSessions[0].duration == TimeInterval(20 * 60))
        #expect(reloaded.focusSessions[0].startedAt == t0.addingTimeInterval(15 * 60))
    }

    @Test func stopWhilePausedEndsAtPauseTime() {
        let (dir, fileURL) = tempFileURL("pause-stop")
        defer { try? FileManager.default.removeItem(at: dir) }
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var clock = t0
        let store = Store(fileURL: fileURL, now: { clock })
        store.startFocus()
        clock = t0.addingTimeInterval(10 * 60)
        store.pauseFocus()
        clock = t0.addingTimeInterval(40 * 60)
        let session = store.stopFocus()
        #expect(session?.endedAt == t0.addingTimeInterval(10 * 60))
        #expect(session?.duration == TimeInterval(10 * 60))
        #expect(session?.startedAt == t0)
        #expect(!store.isFocusPaused)
    }

    @Test func pausedStatePersistsAcrossReload() {
        let (dir, fileURL) = tempFileURL("pause-reload")
        defer { try? FileManager.default.removeItem(at: dir) }
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var clock = t0
        let store = Store(fileURL: fileURL, now: { clock })
        store.startFocus()
        clock = t0.addingTimeInterval(10 * 60)
        store.pauseFocus()

        clock = t0.addingTimeInterval(20 * 60)
        let reloaded = Store(fileURL: fileURL, now: { clock })
        #expect(reloaded.isFocusPaused)
        #expect(reloaded.focusPausedElapsed == TimeInterval(10 * 60))
        #expect(reloaded.focusElapsed() == 10 * 60)

        reloaded.resumeFocus()
        clock = t0.addingTimeInterval(25 * 60)
        #expect(reloaded.focusElapsed() == 15 * 60)
        reloaded.stopFocus()
        #expect(reloaded.focusSessions[0].duration == TimeInterval(15 * 60))
        #expect(reloaded.focusSessions[0].startedAt == t0.addingTimeInterval(10 * 60))
    }

    @Test func legacyStartedAtSessionsMigrateToEndAndDuration() throws {
        let (dir, fileURL) = tempFileURL("legacy")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let legacy = """
        {
          "todos": [],
          "goals": [],
          "focusSessions": [
            {
              "id": "64A947F0-4D5A-43EF-B6D8-1E1A46938DB2",
              "startedAt": "2026-12-21T18:33:33Z",
              "endedAt": "2026-12-21T19:29:41Z"
            },
            {
              "id": "FE1EB50F-3F8C-483E-BE29-38A72741E376",
              "startedAt": "2026-12-22T14:00:45Z",
              "endedAt": "2026-12-22T14:40:24Z",
              "pausedDuration": 300
            }
          ]
        }
        """
        try Data(legacy.utf8).write(to: fileURL)
        let store = Store(fileURL: fileURL)
        #expect(store.focusSessions.count == 2)
        #expect(store.focusSessions[0].duration == 56 * 60 + 8)
        #expect(store.focusSessions[0].startedAt == ISO8601DateFormatter().date(from: "2026-12-21T18:33:33Z"))
        #expect(store.focusSessions[1].duration == (39 * 60 + 39) - 300)
        #expect(store.focusSessions[1].endedAt == ISO8601DateFormatter().date(from: "2026-12-22T14:40:24Z"))

        // 保存后只写结束时间与持续时长
        store.addTodo(title: "触发保存")
        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: fileURL)) as? [String: Any]
        let savedSessions = saved?["focusSessions"] as? [[String: Any]]
        let keys = Set((savedSessions?.first ?? [:]).keys)
        #expect(keys == Set(["id", "endedAt", "duration"]))
    }

    @Test func todayDurationSumsTodayOnly() {
        let (dir, fileURL) = tempFileURL("today")
        defer { try? FileManager.default.removeItem(at: dir) }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var clock = t0
        let store = Store(fileURL: fileURL, calendar: cal, now: { clock })

        store.startFocus()
        clock = t0.addingTimeInterval(25 * 60)
        store.stopFocus()

        clock = clock.addingTimeInterval(24 * 3600)
        store.startFocus()
        clock = clock.addingTimeInterval(10 * 60)
        store.stopFocus()

        #expect(store.todayFocusDuration(now: clock) == 10 * 60)
        #expect(store.todayFocusDuration(now: clock.addingTimeInterval(-24 * 3600)) == 25 * 60)
    }
}
