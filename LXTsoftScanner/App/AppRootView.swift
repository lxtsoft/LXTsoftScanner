import SwiftUI

struct AppRootView: View {
    @EnvironmentObject private var lockService: AppLockService

    var body: some View {
        Group {
            if lockService.isEnabled && !lockService.isUnlocked {
                LockView()
            } else {
                MainTabView()
            }
        }
        .tint(.scanAccent)
    }
}

struct MainTabView: View {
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
    }
}
