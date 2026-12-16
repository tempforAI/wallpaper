import SwiftUI
import WallpaperKit

@main
struct WallpaperiOSApp: App {
    @StateObject private var env = AppEnvironment()

    var body: some Scene {
        WindowGroup {
            IOSRootView()
                .appEnvironment(env)
                .task { env.start() }
        }
    }
}

enum IOSTab: Hashable {
    case home, categories, upload, profile
}

/// Tabs 首页 / 分类 / 发布 / 我的, each with its own navigation stack.
struct IOSRootView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var tab: IOSTab = .home

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack {
                FeedView(service: env.service)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            NavigationLink(value: AppRoute.search) {
                                Image(systemName: "magnifyingglass")
                            }
                            .accessibilityLabel(Text("搜索"))
                        }
                    }
                    .appNavigationDestinations()
            }
            .tabItem { Label("首页", systemImage: "house") }
            .tag(IOSTab.home)

            NavigationStack {
                CategoriesView(service: env.service)
                    .appNavigationDestinations()
            }
            .tabItem { Label("分类", systemImage: "square.grid.2x2") }
            .tag(IOSTab.categories)

            NavigationStack {
                UploadView(service: env.service)
                    .appNavigationDestinations()
            }
            .tabItem { Label("发布", systemImage: "plus.square") }
            .tag(IOSTab.upload)

            NavigationStack {
                ProfileView()
                    .appNavigationDestinations()
            }
            .tabItem { Label("我的", systemImage: "person") }
            .tag(IOSTab.profile)
        }
        .id(env.configurationID)
        .appSheets(env)
    }
}
