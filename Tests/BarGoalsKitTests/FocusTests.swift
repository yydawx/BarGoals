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
        #expect(store.focusSessions[0].duration == 25 * 60)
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
        // 改成实际起止时间：25 分 30 秒
        let newEnd = t0.addingTimeInterval(25 * 60 + 30)
        store.updateFocusSession(id: id, startedAt: t0, endedAt: newEnd)
        #expect(store.focusSessions[0].duration == 25 * 60 + 30)
        #expect(store.focusSessions[0].startedAt == t0)
        #expect(store.focusSessions[0].endedAt == newEnd)

        // 结束早于开始 → 夹到与开始相同（0 时长）
        store.updateFocusSession(id: id, startedAt: t0.addingTimeInterval(30 * 60), endedAt: t0.addingTimeInterval(10 * 60))
        #expect(store.focusSessions[0].duration == 0)
        #expect(store.focusSessions[0].startedAt == t0.addingTimeInterval(30 * 60))

        store.deleteFocusSession(id: id)
        #expect(store.focusSessions.isEmpty)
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
