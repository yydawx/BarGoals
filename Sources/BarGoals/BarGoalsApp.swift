import SwiftUI
import BarGoalsKit

@main
struct BarGoalsApp: App {
    @StateObject private var store: Store
    @StateObject private var coordinator: InspectionCoordinator
    private let floatPanel: FocusFloatPanelController

    init() {
        let store = Store()
        let coordinator = InspectionCoordinator(store: store)
        let floatPanel = FocusFloatPanelController(store: store)
        _store = StateObject(wrappedValue: store)
        _coordinator = StateObject(wrappedValue: coordinator)
        self.floatPanel = floatPanel
        coordinator.start()
        floatPanel.start()
    }

    var body: some Scene {
        MenuBarExtra {
            ContentView(store: store, coordinator: coordinator)
        } label: {
            MenuBarLabel(store: store)
        }
        .menuBarExtraStyle(.window)

        Window("AI 巡检报告", id: "report") {
            ReportView(store: store, coordinator: coordinator)
        }
        .defaultSize(width: 500, height: 560)

        Settings {
            SettingsView(store: store, coordinator: coordinator)
        }
    }
}

struct MenuBarLabel: View {
    @ObservedObject var store: Store

    var body: some View {
        let remaining = store.remainingCount
        if remaining > 0 {
            Label("\(remaining)", systemImage: "checklist")
        } else {
            Image(systemName: "checklist")
        }
    }
}
