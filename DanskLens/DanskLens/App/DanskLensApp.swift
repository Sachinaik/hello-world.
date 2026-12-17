import SwiftData
import SwiftUI

@main
struct DanskLensApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
                .task { Haptics.prepare() }
        }
        // SwiftData store shared with StorageManager, so @Query in History and
        // the camera's logging path see exactly the same rows.
        .modelContainer(StorageManager.shared.container)
    }
}
