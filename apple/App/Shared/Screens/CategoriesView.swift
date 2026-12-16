import SwiftUI
import WallpaperKit

/// 分类: category covers and popular tags.
struct CategoriesView: View {
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var model: CategoriesViewModel

    init(service: any WallpaperService) {
        _model = StateObject(wrappedValue: CategoriesViewModel(service: service))
    }

    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 260), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if model.categories.isEmpty && model.isLoading {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                } else if model.categories.isEmpty, let message = model.errorMessage {
                    ContentUnavailableView {
                        Label("加载失败", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("重试") { Task { await model.load() } }
                    }
                } else {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(model.categories) { category in
                            NavigationLink(value: AppRoute.category(category)) {
                                CategoryTile(category: category)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if !model.tags.isEmpty {
                        Text("热门标签").font(.headline)
                        TagFlow(tags: model.tags)
                    }
                }
            }
            .padding()
        }
        .navigationTitle("分类")
        .toolbar {
            if env.isDemoMode {
                ToolbarItem(placement: .automatic) { DemoBadge() }
            }
        }
        .task {
            if model.categories.isEmpty { await model.load() }
        }
        .refreshable { await model.load() }
    }
}

struct CategoryTile: View {
    let category: WallpaperCategory

    var body: some View {
        Color.clear
            .aspectRatio(16.0 / 10.0, contentMode: .fit)
            .overlay {
                RemoteImage(urlString: category.coverUrl, maxPixelSize: 600)
            }
            .overlay {
                LinearGradient(colors: [.clear, .black.opacity(0.35)], startPoint: .center, endPoint: .bottom)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .bottomLeading) {
                Text(category.name)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .shadow(radius: 3)
                    .padding(10)
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(category.name))
            .accessibilityAddTraits(.isButton)
    }
}

/// Wrapping row of tag chips.
struct TagFlow: View {
    let tags: [PopularTag]

    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(tags) { tag in
                NavigationLink(value: AppRoute.tag(tag.name)) {
                    FilterChip(title: "#\(tag.name)")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("标签 \(tag.name)，\(tag.count) 张"))
            }
        }
    }
}

/// Left-to-right wrapping layout.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            x += size.width + spacing
            widest = max(widest, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                y += rowHeight + spacing
                x = bounds.minX
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
