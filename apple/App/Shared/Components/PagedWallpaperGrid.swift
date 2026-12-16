import SwiftUI
import WallpaperKit

/// Scrollable waterfall of wallpapers backed by a `PagedList`, with
/// pull-to-refresh, infinite scrolling and loading / empty / error states.
struct PagedWallpaperGrid<Header: View>: View {
    @ObservedObject var list: PagedList<Wallpaper>
    var emptyTitle: String = String(localized: "暂无壁纸")
    var emptySystemImage: String = "photo.on.rectangle.angled"
    var emptyDescription: String?
    @ViewBuilder var header: () -> Header

    var body: some View {
        GeometryReader { proxy in
            let columns = WaterfallLayout.columns(for: proxy.size.width - 24)
            ScrollView {
                VStack(spacing: 12) {
                    header()
                    content(columns: columns)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 16)
            }
            .refreshable { await list.refresh() }
        }
    }

    @ViewBuilder
    private func content(columns: Int) -> some View {
        if list.items.isEmpty {
            if list.isLoading || !list.hasLoaded {
                ProgressView()
                    .controlSize(.large)
                    .frame(maxWidth: .infinity, minHeight: 240)
            } else if let message = list.errorMessage {
                ContentUnavailableView {
                    Label("加载失败", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(message)
                } actions: {
                    Button("重试") { Task { await list.refresh() } }
                        .buttonStyle(.borderedProminent)
                }
                .frame(minHeight: 320)
            } else {
                ContentUnavailableView {
                    Label(emptyTitle, systemImage: emptySystemImage)
                } description: {
                    if let emptyDescription { Text(emptyDescription) }
                }
                .frame(minHeight: 320)
            }
        } else {
            WaterfallGrid(items: list.items, columns: columns, aspectRatio: { $0.displayAspectRatio }) { wallpaper in
                NavigationLink(value: AppRoute.wallpaper(wallpaper)) {
                    WallpaperCard(wallpaper: wallpaper)
                }
                .buttonStyle(.plain)
                .task { await list.loadMoreIfNeeded(currentItem: wallpaper) }
            }
            footer
        }
    }

    @ViewBuilder
    private var footer: some View {
        if list.isLoadingMore {
            ProgressView().padding()
        } else if let message = list.errorMessage {
            VStack(spacing: 8) {
                Text(message).font(.footnote).foregroundStyle(.secondary)
                Button("重试") { Task { await list.loadMore() } }
            }
            .padding()
        } else if list.reachedEnd {
            Text("已经到底了")
                .font(.footnote)
                .foregroundStyle(.tertiary)
                .padding()
        }
    }
}

extension PagedWallpaperGrid where Header == EmptyView {
    init(list: PagedList<Wallpaper>, emptyTitle: String = String(localized: "暂无壁纸"), emptySystemImage: String = "photo.on.rectangle.angled", emptyDescription: String? = nil) {
        self.init(list: list, emptyTitle: emptyTitle, emptySystemImage: emptySystemImage, emptyDescription: emptyDescription, header: { EmptyView() })
    }
}
