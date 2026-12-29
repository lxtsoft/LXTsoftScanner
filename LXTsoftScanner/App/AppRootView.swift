import SwiftUI

struct AppRootView: View {
    var body: some View {
        MainTabView()
            .tint(.scanAccent)
    }
}

struct MainTabView: View {
    @EnvironmentObject private var importRouter: ImportRouter
    @State private var selectedTab = 0

    var body: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                HomeView()
            }
            .tabItem {
                Label("文档", systemImage: "square.grid.2x2")
            }
            .tag(0)

            NavigationStack {
                ToolsView()
            }
            .tabItem {
                Label("工具", systemImage: "wrench.and.screwdriver")
            }
            .tag(1)

            NavigationStack {
                SettingsView()
            }
            .tabItem {
                Label("设置", systemImage: "gearshape")
            }
            .tag(2)
        }
        .onChange(of: importRouter.pendingURL) { url in
            if url != nil { selectedTab = 0 }
        }
    }
}
