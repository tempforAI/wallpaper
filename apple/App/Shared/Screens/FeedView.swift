import SwiftUI
import WallpaperKit

/// 首页: 推荐 / 最新 / 热门 / 关注 tabs, filters and the waterfall grid.
struct FeedView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var session: SessionStore
    @StateObject private var model: FeedViewModel

    init(service: any WallpaperService) {
        _model = StateObject(wrappedValue: FeedViewModel(service: service))
    }

    var body: some View {
        PagedWallpaperGrid(
            list: model.list,
            emptyTitle: model.tab == .following ? String(localized: "关注的创作者还没有发布作品") : String(localized: "暂无壁纸"),
            emptyDescription: model.hasActiveFilters ? String(localized: "试试清除筛选条件") : nil
        ) {
            FeedHeader(model: model)
        }
        .navigationTitle("发现")
        .toolbar {
            if env.isDemoMode {
                ToolbarItem(placement: .automatic) { DemoBadge() }
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task { await model.reload() }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .help("刷新")
                .accessibilityLabel(Text("刷新"))
            }
        }
        .task {
            await model.loadIfNeeded()
            await model.loadFilters()
        }
        .onChange(of: model.currentQuery) { _, query in
            if query.tab.requiresLogin && !session.isLoggedIn {
                env.requireLogin()
            }
            Task { await model.loadIfNeeded() }
        }
        .onChange(of: session.user?.id) { _, _ in
            Task { await model.reload() }
        }
    }
}

/// Tab picker plus category / kind / tag filters.
struct FeedHeader: View {
    @ObservedObject var model: FeedViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("频道", selection: $model.tab) {
                ForEach(FeedTab.allCases) { tab in
                    Text(tab.title).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Menu {
                        Button("全部分类") { model.category = nil }
                        Divider()
                        ForEach(model.categories) { category in
                            Button(category.name) { model.category = category }
                        }
                    } label: {
                        FilterChip(title: model.category?.name ?? String(localized: "分类"), isActive: model.category != nil, systemImage: "square.grid.2x2")
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .fixedSize()

                    Menu {
                        Button("全部类型") { model.kind = nil }
                        Divider()
                        ForEach(WallpaperKind.allCases) { kind in
                            Button {
                                model.kind = kind
                            } label: {
                                Label(kind.title, systemImage: kind.systemImage)
                            }
                        }
                    } label: {
                        FilterChip(title: model.kind?.title ?? String(localized: "类型"), isActive: model.kind != nil, systemImage: "slider.horizontal.3")
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .fixedSize()

                    if model.hasActiveFilters {
                        Button {
                            model.clearFilters()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("清除筛选"))
                    }

                    ForEach(model.popularTags.prefix(12)) { tag in
                        Button {
                            model.tag = model.tag == tag.name ? nil : tag.name
                        } label: {
                            FilterChip(title: "#\(tag.name)", isActive: model.tag == tag.name)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(.top, 8)
    }
}

struct FilterChip: View {
    let title: String
    var isActive: Bool = false
    var systemImage: String?

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage {
                Image(systemName: systemImage).accessibilityHidden(true)
            }
            Text(title).lineLimit(1)
        }
        .font(.subheadline)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Capsule().fill(isActive ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.12))
        )
        .foregroundStyle(isActive ? Color.accentColor : Color.primary)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

/// A feed pinned to one category or tag (pushed from 分类 / tag chips).
struct FilteredFeedScreen: View {
    let title: String
    @StateObject private var model: FeedViewModel

    init(title: String, service: any WallpaperService, category: WallpaperCategory?, tag: String?) {
        self.title = title
        _model = StateObject(wrappedValue: FeedViewModel(service: service, tab: .popular, category: category, tag: tag))
    }

    var body: some View {
        PagedWallpaperGrid(list: model.list) {
            Picker("排序", selection: $model.tab) {
                Text(FeedTab.popular.title).tag(FeedTab.popular)
                Text(FeedTab.latest.title).tag(FeedTab.latest)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.top, 8)
        }
        .inlineNavigationTitle(title)
        .task { await model.loadIfNeeded() }
        .onChange(of: model.tab) { _, _ in
            Task { await model.loadIfNeeded() }
        }
    }
}
