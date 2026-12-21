import SwiftUI
import BarGoalsKit

@main
struct BarGoalsApp: App {
    @StateObject private var store = Store()

    var body: some Scene {
        MenuBarExtra {
            ContentView(store: store)
        } label: {
            MenuBarLabel(store: store)
        }
        .menuBarExtraStyle(.window)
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
