import SwiftUI

@main
@MainActor
struct LXTsoftScannerApp: App {
    @StateObject private var store = DocumentStore()
    @StateObject private var lockService = AppLockService()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            AppRootView()
                .environmentObject(store)
                .environmentObject(lockService)
                .preferredColorScheme(nil)
        }
        .onChange(of: scenePhase) { newPhase in
            if newPhase != .active {
                lockService.lock()
            }
        }
    }
}
