import SwiftUI
import WallpaperKit

/// Loads an image through `ImageLoader` (memory + disk cache, `mock://` aware)
/// and draws it downsampled to `maxPixelSize`.
struct RemoteImage: View {
    let urlString: String?
    var maxPixelSize: Int = 800
    var contentMode: ContentMode = .fill

    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            } else {
                Rectangle()
                    .fill(Color.secondary.opacity(0.15))
                    .overlay {
                        if failed {
                            Image(systemName: "photo")
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                    }
            }
        }
        .task(id: urlString) {
            await load()
        }
    }

    private func load() async {
        guard let urlString, !urlString.isEmpty else {
            image = nil
            failed = true
            return
        }
        failed = false
        do {
            let loaded = try await ImageLoader.shared.image(for: urlString, maxPixelSize: maxPixelSize)
            withAnimation(.easeOut(duration: 0.2)) { image = loaded }
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

/// Round avatar with an initial-letter fallback.
struct AvatarView: View {
    let urlString: String?
    let name: String
    var size: CGFloat = 32

    var body: some View {
        Group {
            if let urlString, !urlString.isEmpty {
                RemoteImage(urlString: urlString, maxPixelSize: Int(size * 3))
            } else {
                ZStack {
                    Circle().fill(Color.accentColor.opacity(0.25))
                    Text(String(name.prefix(1)))
                        .font(.system(size: size * 0.45, weight: .semibold))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}
