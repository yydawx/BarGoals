import AppKit
import Foundation
import Testing
@testable import BarGoalsKit

@MainActor
struct FocusFloatPanelTests {
    @Test func panelFollowsSettingAndFloatsAboveEverything() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bg-float-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = Store(fileURL: dir.appendingPathComponent("data.json"))
        let suite = "bg-float-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let controller = FocusFloatPanelController(store: store, defaults: defaults, autosaveName: nil)
        controller.syncVisibility()
        #expect(controller.panel == nil)
        #expect(!controller.isPanelVisible)

        defaults.set(true, forKey: FocusFloatPanelSetting.key)
        controller.syncVisibility()
        #expect(controller.isPanelVisible)
        #expect(controller.panel?.level == .floating)
        #expect(controller.panel?.isMovableByWindowBackground == true)
        #expect(controller.panel?.isOpaque == false)
        #expect(controller.panel?.styleMask.contains(.nonactivatingPanel) == true)
        #expect(controller.panel?.collectionBehavior.contains(.canJoinAllSpaces) == true)
        #expect(controller.panel?.collectionBehavior.contains(.fullScreenAuxiliary) == true)

        defaults.set(false, forKey: FocusFloatPanelSetting.key)
        controller.syncVisibility()
        #expect(!controller.isPanelVisible)
    }

    @Test func settingChangeShowsAndHidesPanel() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bg-float-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = Store(fileURL: dir.appendingPathComponent("data.json"))
        let suite = "bg-float-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: FocusFloatPanelSetting.key)

        let controller = FocusFloatPanelController(store: store, defaults: defaults, autosaveName: nil)
        controller.start()
        try await Task.sleep(for: .milliseconds(150))
        #expect(!controller.isPanelVisible)

        defaults.set(true, forKey: FocusFloatPanelSetting.key)
        try await Task.sleep(for: .milliseconds(250))
        #expect(controller.isPanelVisible)

        defaults.set(false, forKey: FocusFloatPanelSetting.key)
        try await Task.sleep(for: .milliseconds(250))
        #expect(!controller.isPanelVisible)
    }
}
