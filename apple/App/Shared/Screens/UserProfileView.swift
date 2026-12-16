import SwiftUI
import WallpaperKit

/// Another creator's page: stats, follow button and approved wallpapers.
struct UserProfileView: View {
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var model: UserProfileViewModel

    init(userId: String, service: any WallpaperService) {
        _model = StateObject(wrappedValue: UserProfileViewModel(userId: userId, service: service))
    }

    var body: some View {
        PagedWallpaperGrid(list: model.wallpapers, emptyTitle: String(localized: "还没有发布作品")) {
            if let profile = model.profile {
                header(profile)
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .inlineNavigationTitle(model.profile?.displayName ?? "")
        .task { await model.load() }
        .errorAlert($model.errorMessage)
    }

    private func header(_ profile: UserProfile) -> some View {
        VStack(spacing: 10) {
            AvatarView(urlString: profile.avatarUrl, name: profile.displayName, size: 84)
            Text(profile.displayName).font(.title2.weight(.semibold))
            if !profile.bio.isEmpty {
                Text(profile.bio)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            HStack(spacing: 28) {
                stat(profile.stats.wallpapers, String(localized: "作品"))
                stat(profile.stats.followers, String(localized: "粉丝"))
                stat(profile.stats.following, String(localized: "关注"))
                stat(profile.stats.likesReceived, String(localized: "获赞"))
            }
            if !profile.viewer.isSelf {
                Button(profile.viewer.following ? "已关注" : "关注") {
                    guard env.requireLogin() else { return }
                    Task { await model.toggleFollow() }
                }
                .buttonStyle(.borderedProminent)
                .tint(profile.viewer.following ? Color.gray : Color.accentColor)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }

    private func stat(_ value: Int, _ title: String) -> some View {
        VStack(spacing: 2) {
            Text(Formatters.count(value)).font(.headline).monospacedDigit()
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Generic list: my uploads, favorites, likes, downloads, a user's works, related.
struct WallpaperListScreen: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var session: SessionStore
    @StateObject private var model: WallpaperListViewModel
    @State private var statusFilter: WallpaperStatus?

    init(source: WallpaperListSource, service: any WallpaperService) {
        _model = StateObject(wrappedValue: WallpaperListViewModel(source: source, service: service))
    }

    private var isMyUploads: Bool {
        if case .myUploads = model.source { return true }
        return false
    }

    var body: some View {
        Group {
            if model.source.requiresLogin && !session.isLoggedIn {
                ContentUnavailableView {
                    Label("请先登录", systemImage: "person.crop.circle.badge.questionmark")
                } actions: {
                    Button("登录") { env.isLoginPresented = true }
                        .buttonStyle(.borderedProminent)
                }
            } else if isMyUploads {
                MyUploadsGrid(model: model)
            } else {
                PagedWallpaperGrid(list: model.list)
            }
        }
        .inlineNavigationTitle(model.source.title)
        .task { await model.loadIfNeeded() }
        .onChange(of: session.user?.id) { _, _ in
            Task { await model.list.refresh() }
        }
        .errorAlert($model.errorMessage)
    }
}

/// My uploads with review status and delete.
private struct MyUploadsGrid: View {
    @ObservedObject var model: WallpaperListViewModel
    @ObservedObject private var list: PagedList<Wallpaper>
    @State private var pendingDelete: Wallpaper?

    init(model: WallpaperListViewModel) {
        _model = ObservedObject(wrappedValue: model)
        _list = ObservedObject(wrappedValue: model.list)
    }

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 240), spacing: 12)]

    var body: some View {
        ScrollView {
            if list.items.isEmpty {
                if list.hasLoaded {
                    ContentUnavailableView("还没有作品", systemImage: "square.and.arrow.up", description: Text("在「发布」里上传你的第一张壁纸"))
                        .frame(minHeight: 320)
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 240)
                }
            } else {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(list.items) { wallpaper in
                        VStack(alignment: .leading, spacing: 4) {
                            NavigationLink(value: AppRoute.wallpaper(wallpaper)) {
                                WallpaperCard(wallpaper: wallpaper)
                            }
                            .buttonStyle(.plain)
                            HStack {
                                Text(wallpaper.status.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(color(for: wallpaper.status))
                                Spacer()
                                Button {
                                    pendingDelete = wallpaper
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel(Text("删除 \(wallpaper.title)"))
                            }
                            if wallpaper.status == .rejected, let reason = wallpaper.rejectReason, !reason.isEmpty {
                                Text(reason)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(3)
                            }
                        }
                        .task { await list.loadMoreIfNeeded(currentItem: wallpaper) }
                    }
                }
                .padding(12)
            }
        }
        .refreshable { await list.refresh() }
        .confirmationDialog("删除这张壁纸？", isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        ), titleVisibility: .visible, presenting: pendingDelete) { wallpaper in
            Button("删除", role: .destructive) {
                Task { await model.delete(wallpaper) }
            }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("删除后无法恢复。")
        }
    }

    private func color(for status: WallpaperStatus) -> Color {
        switch status {
        case .approved: return .green
        case .pending: return .orange
        case .rejected: return .red
        case .removed: return .secondary
        }
    }
}
