import SwiftUI
import WallpaperKit

/// Full preview (looping video for live wallpapers), actions, unlock options,
/// creator, tags, details and related wallpapers.
struct WallpaperDetailView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var purchases: PurchaseManager
    @StateObject private var model: DetailViewModel
    @State private var showComments = false
    @State private var showReport = false
    @State private var isMuted = true

    init(wallpaper: Wallpaper, service: any WallpaperService, downloads: DownloadManager) {
        _model = StateObject(wrappedValue: DetailViewModel(wallpaper: wallpaper, service: service, downloads: downloads))
    }

    private var wallpaper: Wallpaper { model.wallpaper }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                preview
                header
                actionBar
                unlockOrApply
                creatorRow
                if !wallpaper.description.isEmpty {
                    Text(wallpaper.description)
                        .font(.body)
                        .textSelection(.enabled)
                }
                tagList
                infoGrid
                relatedSection
            }
            .padding()
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .inlineNavigationTitle(wallpaper.title)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        if env.requireLogin() { showReport = true }
                    } label: {
                        Label("举报", systemImage: "exclamationmark.bubble")
                    }
                } label: {
                    Label("更多", systemImage: "ellipsis.circle")
                }
                .accessibilityLabel(Text("更多操作"))
            }
        }
        .task { await model.load() }
        .onChange(of: env.paywall?.id) { _, newValue in
            if newValue == nil { Task { await model.load() } }
        }
        .onChange(of: session.user?.id) { _, _ in
            Task { await model.load() }
        }
        .sheet(isPresented: $showComments) {
            CommentsSheet(wallpaperId: wallpaper.id, initialCount: wallpaper.stats.comments, service: env.service) { count in
                model.applyCommentCount(count)
            }
            .appEnvironment(env)
        }
        .confirmationDialog("举报原因", isPresented: $showReport, titleVisibility: .visible) {
            ForEach(ReportReason.allCases, id: \.self) { reason in
                Button(reason.title) {
                    Task { await model.report(reason: reason.rawValue) }
                }
            }
            Button("取消", role: .cancel) {}
        }
        .errorAlert($model.errorMessage)
        .alert("提示", isPresented: Binding(
            get: { model.infoMessage != nil },
            set: { if !$0 { model.infoMessage = nil } }
        )) {
            Button("好") { model.infoMessage = nil }
        } message: {
            Text(model.infoMessage ?? "")
        }
    }

    // MARK: - Sections

    private var preview: some View {
        let ratio = CGFloat(wallpaper.displayAspectRatio)
        return Color.clear
            .aspectRatio(ratio, contentMode: .fit)
            .frame(maxHeight: 560)
            .overlay {
                if wallpaper.kind == .live, let video = wallpaper.previewVideoUrl {
                    LoopingVideoView(urlString: video, posterURL: wallpaper.previewImageUrl, muted: isMuted, gravity: .resizeAspect)
                } else {
                    RemoteImage(urlString: wallpaper.previewImageUrl, maxPixelSize: 2400, contentMode: .fit)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                if wallpaper.kind == .live, wallpaper.previewVideoUrl != nil {
                    Button {
                        isMuted.toggle()
                    } label: {
                        Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .padding(8)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(10)
                    .accessibilityLabel(isMuted ? Text("打开声音") : Text("静音"))
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityLabel(Text(wallpaper.title))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(wallpaper.title)
                    .font(.title2.weight(.semibold))
                AccessBadge(wallpaper: wallpaper, priceText: purchases.displayPrice(for: wallpaper))
                Spacer()
            }
            HStack(spacing: 10) {
                Label(wallpaper.kind.title, systemImage: wallpaper.kind.systemImage)
                if !wallpaper.resolutionText.isEmpty {
                    Text(wallpaper.resolutionText)
                }
                if let duration = Formatters.duration(milliseconds: wallpaper.durationMs) {
                    Text(duration)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private var actionBar: some View {
        HStack(spacing: 22) {
            actionButton(
                systemImage: wallpaper.viewer.liked ? "heart.fill" : "heart",
                count: wallpaper.stats.likes,
                tint: wallpaper.viewer.liked ? .pink : .primary,
                label: wallpaper.viewer.liked ? String(localized: "取消喜欢") : String(localized: "喜欢")
            ) {
                guard env.requireLogin() else { return }
                Task { await model.toggleLike() }
            }
            actionButton(
                systemImage: wallpaper.viewer.favorited ? "star.fill" : "star",
                count: wallpaper.stats.favorites,
                tint: wallpaper.viewer.favorited ? .yellow : .primary,
                label: wallpaper.viewer.favorited ? String(localized: "取消收藏") : String(localized: "收藏")
            ) {
                guard env.requireLogin() else { return }
                Task { await model.toggleFavorite() }
            }
            actionButton(systemImage: "bubble.right", count: wallpaper.stats.comments, tint: .primary, label: String(localized: "评论")) {
                showComments = true
            }
            Spacer()
            Label(Formatters.count(wallpaper.stats.downloads), systemImage: "arrow.down.circle")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .accessibilityLabel(Text("下载次数 \(wallpaper.stats.downloads)"))
        }
    }

    private func actionButton(systemImage: String, count: Int, tint: Color, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .foregroundStyle(tint)
                Text(Formatters.count(count))
                    .monospacedDigit()
            }
            .font(.headline)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text("\(count)"))
    }

    @ViewBuilder
    private var unlockOrApply: some View {
        if wallpaper.viewer.entitled {
            if let downloaded = model.downloaded {
                ApplyActionsView(wallpaper: wallpaper, downloaded: downloaded)
            } else if let progress = model.downloadProgress {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: progress)
                    Text("正在下载 \(progress.formatted(.percent.precision(.fractionLength(0))))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Button {
                    if wallpaper.access != .free && !env.requireLogin() { return }
                    Task { await model.download() }
                } label: {
                    Label("下载原图", systemImage: "arrow.down.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(model.isDownloading)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                switch wallpaper.access {
                case .membership:
                    Button {
                        env.presentPaywall(for: wallpaper)
                    } label: {
                        Label("开通会员，免费下载", systemImage: "crown.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .controlSize(.large)
                    Text("会员可下载全部会员壁纸")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .paid:
                    Button {
                        env.presentPaywall(for: wallpaper)
                    } label: {
                        Label(buyTitle, systemImage: "lock.open.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.pink)
                    .controlSize(.large)
                    Text("一次购买，永久下载")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .free:
                    EmptyView()
                }
            }
        }
    }

    private var buyTitle: String {
        if let price = purchases.displayPrice(for: wallpaper) {
            return String(localized: "购买 \(price)")
        }
        return String(localized: "购买")
    }

    @ViewBuilder
    private var creatorRow: some View {
        let creator = wallpaper.creator
        HStack(spacing: 10) {
            NavigationLink(value: AppRoute.user(creator.id)) {
                HStack(spacing: 10) {
                    AvatarView(urlString: creator.avatarUrl, name: creator.displayName, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(creator.displayName).font(.headline)
                        if let profile = model.creator {
                            Text("\(Formatters.count(profile.stats.followers)) 粉丝 · \(profile.stats.wallpapers) 作品")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            Spacer()
            if let profile = model.creator, !profile.viewer.isSelf {
                Button(profile.viewer.following ? "已关注" : "关注") {
                    guard env.requireLogin() else { return }
                    Task { await model.toggleFollow() }
                }
                .buttonStyle(.bordered)
                .tint(profile.viewer.following ? Color.secondary : Color.accentColor)
            }
        }
    }

    @ViewBuilder
    private var tagList: some View {
        if !wallpaper.tags.isEmpty || wallpaper.category != nil {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if let category = wallpaper.category {
                        NavigationLink(value: AppRoute.category(category)) {
                            FilterChip(title: category.name, isActive: true, systemImage: "square.grid.2x2")
                        }
                        .buttonStyle(.plain)
                    }
                    ForEach(wallpaper.tags, id: \.self) { tag in
                        NavigationLink(value: AppRoute.tag(tag)) {
                            FilterChip(title: "#\(tag)")
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var infoGrid: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
            GridRow {
                Text("发布时间").foregroundStyle(.secondary)
                Text(Formatters.day(wallpaper.createdAt))
            }
            if !wallpaper.resolutionText.isEmpty {
                GridRow {
                    Text("分辨率").foregroundStyle(.secondary)
                    Text(wallpaper.resolutionText)
                }
            }
            GridRow {
                Text("类型").foregroundStyle(.secondary)
                Text(wallpaper.kind.title)
            }
            GridRow {
                Text("权限").foregroundStyle(.secondary)
                Text(wallpaper.access.title)
            }
        }
        .font(.footnote)
    }

    @ViewBuilder
    private var relatedSection: some View {
        if !model.related.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("相似壁纸").font(.headline)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 10) {
                        ForEach(model.related) { item in
                            NavigationLink(value: AppRoute.wallpaper(item)) {
                                WallpaperCard(wallpaper: item)
                                    .frame(width: 140)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }
}

enum ReportReason: String, CaseIterable {
    case copyright
    case inappropriate
    case spam
    case other

    var title: String {
        switch self {
        case .copyright: return String(localized: "侵犯版权")
        case .inappropriate: return String(localized: "不当内容")
        case .spam: return String(localized: "垃圾广告")
        case .other: return String(localized: "其他")
        }
    }
}
