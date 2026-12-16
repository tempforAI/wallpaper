import AppKit
import SwiftUI
import WallpaperKit

/// macOS: set as desktop (all screens or one), live video desktop, reveal in Finder.
struct ApplyActionsView: View {
    let wallpaper: Wallpaper
    let downloaded: DownloadedWallpaper
    @EnvironmentObject private var desktop: DesktopWallpaperManager

    private var isCurrent: Bool { desktop.state.wallpaperId == wallpaper.id && desktop.state.mode != .none }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    desktop.apply(downloaded)
                } label: {
                    Label(wallpaper.kind == .live ? "设为动态桌面" : "设为桌面", systemImage: "desktopcomputer")
                        .frame(minWidth: 140)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                let screens = desktop.screens
                if screens.count > 1 {
                    Menu {
                        ForEach(screens) { screen in
                            Button(screen.name) {
                                desktop.apply(downloaded, displayIDs: [screen.id])
                            }
                        }
                    } label: {
                        Label("应用到显示器", systemImage: "display.2")
                    }
                    .fixedSize()
                }

                if wallpaper.kind == .live, let poster = downloaded.posterURL {
                    Button("设为静态桌面") {
                        desktop.setImage(poster, wallpaperId: wallpaper.id, title: wallpaper.title)
                    }
                    .help("使用封面图作为普通桌面图片")
                }

                Button {
                    revealInFinder()
                } label: {
                    Image(systemName: "folder")
                }
                .help("在访达中显示")
                .accessibilityLabel(Text("在访达中显示"))
            }
            if isCurrent {
                Label(currentStatus, systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            }
            if wallpaper.kind == .dynamicHEIC {
                Text("昼夜动态壁纸会随时间变化，可在 系统设置 › 墙纸 中调整外观。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var currentStatus: String {
        guard desktop.state.mode == .video else { return String(localized: "当前桌面") }
        return desktop.isPlaying ? String(localized: "正在作为动态桌面播放") : String(localized: "动态桌面已暂停")
    }

    private func revealInFinder() {
        let url = downloaded.videoURL ?? downloaded.imageURL
        if let url {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}
