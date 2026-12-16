import SwiftUI
import WallpaperKit

/// Masonry layout: each item goes into the currently shortest column.
/// Columns are lazy stacks, so long feeds stay cheap.
struct WaterfallGrid<Item: Identifiable, Content: View>: View {
    let items: [Item]
    let columns: Int
    var spacing: CGFloat = 10
    /// Width / height of an item.
    let aspectRatio: (Item) -> Double
    @ViewBuilder let content: (Item) -> Content

    var body: some View {
        let buckets = WaterfallLayout.distribute(items, columns: columns, aspectRatio: aspectRatio)
        HStack(alignment: .top, spacing: spacing) {
            ForEach(buckets.indices, id: \.self) { index in
                LazyVStack(spacing: spacing) {
                    ForEach(buckets[index]) { item in
                        content(item)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .top)
            }
        }
    }
}

enum WaterfallLayout {
    /// Splits `items` into `columns` buckets, keeping order within a column and
    /// always appending to the shortest column (heights in units of column width).
    static func distribute<Item>(_ items: [Item], columns: Int, aspectRatio: (Item) -> Double) -> [[Item]] {
        let count = max(columns, 1)
        var buckets = Array(repeating: [Item](), count: count)
        var heights = Array(repeating: 0.0, count: count)
        for item in items {
            let ratio = aspectRatio(item)
            let height = ratio > 0 ? 1.0 / ratio : 1.0
            var target = 0
            for index in 1..<count where heights[index] < heights[target] - 0.0001 {
                target = index
            }
            buckets[target].append(item)
            heights[target] += height + 0.08 // caption area
        }
        return buckets
    }

    /// Column count for a container width.
    static func columns(for width: CGFloat, minimumColumnWidth: CGFloat = 170, maximum: Int = 6) -> Int {
        guard width > 0 else { return 2 }
        return min(max(Int(width / minimumColumnWidth), 2), maximum)
    }
}
