import SwiftUI

@MainActor
final class ImportRouter: ObservableObject {
    @Published var pendingURL: URL?

    func receive(_ url: URL) {
        pendingURL = url
    }

    func consume() {
        pendingURL = nil
    }
}

@main
@MainActor
struct LXTsoftScannerApp: App {
    @StateObject private var store = DocumentStore()
    @StateObject private var importRouter = ImportRouter()

    var body: some Scene {
        WindowGroup {
            AppRootView()
                .environmentObject(store)
                .environmentObject(importRouter)
                .preferredColorScheme(nil)
                .onOpenURL { importRouter.receive($0) }
        }
    }
}
