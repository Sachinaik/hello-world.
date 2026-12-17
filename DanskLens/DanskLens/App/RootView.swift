import SwiftUI

enum AppTab: Hashable {
    case live
    case history
}

/// Shared navigation state so App Intents (Action Button, Siri, lock screen)
/// can push the app straight back to the live scanner.
@Observable
@MainActor
final class AppNavigator {
    static let shared = AppNavigator()
    var tab: AppTab = .live
    private init() {}

    func requestLiveCamera() {
        tab = .live
    }
}

struct RootView: View {
    @State private var navigator = AppNavigator.shared

    var body: some View {
        TabView(selection: $navigator.tab) {
            Tab(value: AppTab.live) {
                LiveCameraView(selectedTab: $navigator.tab)
                    // Full-screen viewfinder: the tab bar would eat the
                    // thumb zone the controls live in.
                    .toolbar(.hidden, for: .tabBar)
                    .ignoresSafeArea(.keyboard)
            } label: {
                Label("Live", systemImage: "camera.viewfinder")
            }

            Tab(value: AppTab.history) {
                NavigationStack {
                    HistoryView()
                }
            } label: {
                Label("History & Sheet", systemImage: "tablecells")
            }
        }
        .tint(.accentColor)
    }
}
