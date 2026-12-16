import SwiftUI
import WallpaperKit

/// Comments for one wallpaper, newest first, with a composer at the bottom.
struct CommentsSheet: View {
    let onCountChange: (Int) -> Void
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var session: SessionStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: CommentsViewModel
    @ObservedObject private var list: PagedList<WallpaperKit.Comment>
    @FocusState private var composerFocused: Bool

    @State private var count: Int

    init(wallpaperId: String, initialCount: Int, service: any WallpaperService, onCountChange: @escaping (Int) -> Void) {
        let viewModel = CommentsViewModel(wallpaperId: wallpaperId, service: service)
        _model = StateObject(wrappedValue: viewModel)
        _list = ObservedObject(wrappedValue: viewModel.list)
        _count = State(initialValue: initialCount)
        self.onCountChange = onCountChange
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                content
                Divider()
                composer
            }
            .inlineNavigationTitle(String(localized: "评论"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task {
                if !list.hasLoaded { await list.refresh() }
            }
            .errorAlert($model.errorMessage)
        }
        #if os(macOS)
        .frame(minWidth: 420, idealWidth: 480, minHeight: 480, idealHeight: 600)
        #endif
    }

    @ViewBuilder
    private var content: some View {
        if list.items.isEmpty {
            Group {
                if list.isLoading || !list.hasLoaded {
                    ProgressView()
                } else if let message = list.errorMessage {
                    ContentUnavailableView {
                        Label("加载失败", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("重试") { Task { await list.refresh() } }
                    }
                } else {
                    ContentUnavailableView("还没有评论", systemImage: "bubble.left.and.bubble.right", description: Text("来说点什么吧"))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(list.items) { comment in
                    CommentRow(comment: comment)
                        .task { await list.loadMoreIfNeeded(currentItem: comment) }
                        .contextMenu {
                            if comment.canDelete {
                                Button(role: .destructive) {
                                    Task { await delete(comment) }
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                        .swipeActions {
                            if comment.canDelete {
                                Button(role: .destructive) {
                                    Task { await delete(comment) }
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                }
                if list.isLoadingMore {
                    HStack { Spacer(); ProgressView(); Spacer() }
                }
            }
            .listStyle(.plain)
            .refreshable { await list.refresh() }
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(session.isLoggedIn ? String(localized: "写评论…") : String(localized: "登录后发表评论"), text: $model.draft, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...4)
                .focused($composerFocused)
                .disabled(!session.isLoggedIn)
                .onSubmit { Task { await send() } }
            if session.isLoggedIn {
                Button {
                    Task { await send() }
                } label: {
                    if model.isPosting {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "paperplane.fill")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canPost)
                .accessibilityLabel(Text("发送评论"))
                .keyboardShortcut(.return, modifiers: .command)
            } else {
                Button("登录") { env.requireLogin() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(10)
    }

    private func send() async {
        guard model.canPost else { return }
        if await model.post() {
            composerFocused = false
            reportCount(delta: 1)
        }
    }

    private func delete(_ comment: WallpaperKit.Comment) async {
        let before = list.items.count
        await model.delete(comment)
        if list.items.count < before { reportCount(delta: -1) }
    }

    private func reportCount(delta: Int) {
        count = max(0, count + delta)
        onCountChange(count)
    }
}

struct CommentRow: View {
    let comment: WallpaperKit.Comment

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            AvatarView(urlString: comment.user.avatarUrl, name: comment.user.displayName, size: 32)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(comment.user.displayName).font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(Formatters.relative(comment.createdAt))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(comment.body)
                    .font(.body)
                    .textSelection(.enabled)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
