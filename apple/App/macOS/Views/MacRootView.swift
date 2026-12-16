import SwiftUI
import WallpaperKit

enum SidebarItem: String, Hashable, CaseIterable, Identifiable {
    case feed, search, categories, upload, favorites, downloads, profile

    var id: String { rawValue }

    var title: String {
        switch self {
        case .feed: return String(localized: "发现")
        case .search: return String(localized: "搜索")
        case .categories: return String(localized: "分类")
        case .upload: return String(localized: "发布")
        case .favorites: return String(localized: "我的收藏")
        case .downloads: return String(localized: "下载记录")
        case .profile: return String(localized: "我的")
        }
    }

    var systemImage: String {
        switch self {
        case .feed: return "sparkles"
        case .search: return "magnifyingglass"
        case .categories: return "square.grid.2x2"
        case .upload: return "square.and.arrow.up"
        case .favorites: return "star"
        case .downloads: return "arrow.down.circle"
        case .profile: return "person.crop.circle"
        }
    }
}

/// Sidebar + one navigation stack per section.
struct MacRootView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var desktop: DesktopWallpaperManager
    @State private var selection: SidebarItem? = .feed

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section {
                    ForEach([SidebarItem.feed, .search, .categories, .upload]) { item in
                        Label(item.title, systemImage: item.systemImage).tag(item)
                    }
                }
                Section("我的") {
                    ForEach([SidebarItem.favorites, .downloads, .profile]) { item in
                        Label(item.title, systemImage: item.systemImage).tag(item)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 200)
            .safeAreaInset(edge: .bottom) {
                if env.isDemoMode {
                    DemoBadge().padding(8)
                }
            }
        } detail: {
            NavigationStack {
                content(for: selection ?? .feed)
                    .appNavigationDestinations()
            }
            .id(selection)
        }
        .id(env.configurationID)
        .appSheets(env)
        .errorAlert($desktop.errorMessage)
        .task { env.start() }
    }

    @ViewBuilder
    private func content(for item: SidebarItem) -> some View {
        switch item {
        case .feed: FeedView(service: env.service)
        case .search: SearchView(service: env.service)
        case .categories: CategoriesView(service: env.service)
        case .upload: UploadView(service: env.service)
        case .favorites: WallpaperListScreen(source: .collection(.favorites), service: env.service)
        case .downloads: WallpaperListScreen(source: .collection(.downloads), service: env.service)
        case .profile: ProfileView()
        }
    }
}
