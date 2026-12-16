import SwiftUI
import WallpaperKit

/// Grid cell: thumbnail with kind and access badges, title, creator and likes.
struct WallpaperCard: View {
    let wallpaper: Wallpaper
    @EnvironmentObject private var purchases: PurchaseManager

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear
                .aspectRatio(CGFloat(wallpaper.displayAspectRatio), contentMode: .fit)
                .overlay {
                    RemoteImage(urlString: wallpaper.thumbnailUrl, maxPixelSize: 720)
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(alignment: .topLeading) {
                    if wallpaper.kind != .still {
                        Image(systemName: wallpaper.kind.systemImage)
                            .font(.caption.weight(.semibold))
                            .padding(5)
                            .background(.ultraThinMaterial, in: Circle())
                            .padding(6)
                            .accessibilityHidden(true)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    AccessBadge(wallpaper: wallpaper, priceText: purchases.displayPrice(for: wallpaper))
                        .padding(6)
                }

            Text(wallpaper.title)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
            HStack(spacing: 4) {
                Text(wallpaper.creator.displayName)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: wallpaper.viewer.liked ? "heart.fill" : "heart")
                    .foregroundStyle(wallpaper.viewer.liked ? Color.pink : Color.secondary)
                Text(Formatters.count(wallpaper.stats.likes))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityText))
        .accessibilityAddTraits(.isButton)
    }

    private var accessibilityText: String {
        var parts = [wallpaper.title, wallpaper.kind.title, wallpaper.access.title, wallpaper.creator.displayName]
        parts.append(String(localized: "\(wallpaper.stats.likes) 个赞"))
        return parts.joined(separator: "，")
    }
}
