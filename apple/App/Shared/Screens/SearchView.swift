import SwiftUI
import WallpaperKit

/// Searches wallpapers (title, tags) and creators.
struct SearchView: View {
    @StateObject private var model: SearchViewModel

    init(service: any WallpaperService) {
        _model = StateObject(wrappedValue: SearchViewModel(service: service))
    }

    var body: some View {
        Group {
            if model.searchedText == nil {
                ContentUnavailableView("搜索壁纸和创作者", systemImage: "magnifyingglass", description: Text("输入关键词，例如 星空、猫、赛博"))
            } else {
                PagedWallpaperGrid(list: model.results, emptyTitle: String(localized: "没有找到相关壁纸"), emptySystemImage: "magnifyingglass") {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("类型", selection: $model.kind) {
                            Text("全部").tag(WallpaperKind?.none)
                            ForEach(WallpaperKind.allCases) { kind in
                                Text(kind.title).tag(WallpaperKind?.some(kind))
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()

                        if !model.users.isEmpty {
                            Text("创作者").font(.headline)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 14) {
                                    ForEach(model.users) { user in
                                        NavigationLink(value: AppRoute.user(user.id)) {
                                            VStack(spacing: 4) {
                                                AvatarView(urlString: user.avatarUrl, name: user.displayName, size: 52)
                                                Text(user.displayName)
                                                    .font(.caption)
                                                    .lineLimit(1)
                                            }
                                            .frame(width: 72)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel(Text(user.displayName))
                                    }
                                }
                            }
                            Text("壁纸").font(.headline)
                        }
                    }
                    .padding(.top, 8)
                }
            }
        }
        .navigationTitle("搜索")
        .searchable(text: $model.query, prompt: Text("搜索壁纸、标签、创作者"))
        .onSubmit(of: .search) {
            Task { await model.search() }
        }
        .onChange(of: model.kind) { _, _ in
            Task { await model.search() }
        }
        .onChange(of: model.query) { _, newValue in
            if newValue.isEmpty { Task { await model.search() } }
        }
    }
}
