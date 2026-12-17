import AppIntents
import SwiftUI

/// Launches straight into the live Danish scanner.
///
/// Surfaces on the Action Button (Settings › Action Button › Shortcut),
/// in Spotlight, on the Lock Screen and in Siri — all without opening the app
/// first and tapping anything.
struct OpenCameraIntent: AppIntent {
    static var title: LocalizedStringResource = "Scan Danish Text"
    static var description = IntentDescription(
        "Opens DanskLens directly in the live Danish-to-English camera translator.",
        categoryName: "Scanning"
    )

    /// Bring the app to the front; the scanner is already the root screen.
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppNavigator.shared.requestLiveCamera()
        return .result()
    }
}

/// Jump to the saved-words list and the export button.
struct OpenHistoryIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Danish Word Log"
    static var description = IntentDescription(
        "Opens the DanskLens history so you can search or export the master sheet.",
        categoryName: "Scanning"
    )
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppNavigator.shared.tab = .history
        return .result()
    }
}

struct DanskLensShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenCameraIntent(),
            phrases: [
                "Scan Danish with \(.applicationName)",
                "Open \(.applicationName) scanner",
                "Translate Danish with \(.applicationName)"
            ],
            shortTitle: "Scan Danish",
            systemImageName: "camera.viewfinder"
        )
        AppShortcut(
            intent: OpenHistoryIntent(),
            phrases: [
                "Show my \(.applicationName) words",
                "Open \(.applicationName) history"
            ],
            shortTitle: "Word Log",
            systemImageName: "tablecells"
        )
    }
}
