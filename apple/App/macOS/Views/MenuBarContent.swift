import AppKit
import SwiftUI
import WallpaperKit

/// Menu bar extra: next favorite, pause/stop video, open app, settings, quit.
struct MenuBarContent: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var session: SessionStore
    @EnvironmentObject private var desktop: DesktopWallpaperManager
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if let title = desktop.state.title, desktop.state.mode != .none {
            Text("当前：\(title)")
        }
        Button("下一张（收藏）") {
            Task { await nextFavorite() }
        }
        .disabled(!session.isLoggedIn)

        if desktop.state.mode == .video {
            Button(desktop.state.userPaused ? "继续播放动态壁纸" : "暂停动态壁纸") {
                desktop.togglePause()
            }
            Button("停止动态壁纸") {
                desktop.stopVideo()
            }
        }

        Divider()

        Button("打开壁纸") {
            openWindow(id: WallpaperMacApp.mainWindowID)
            NSApp.activate()
        }
        SettingsLink {
            Text("设置…")
        }
        Divider()
        Button("退出") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }

    private func nextFavorite() async {
        do {
            try await FavoritesRotator.applyNext(env: env, desktop: desktop)
        } catch {
            desktop.errorMessage = ErrorText.message(for: error)
            openWindow(id: WallpaperMacApp.mainWindowID)
            NSApp.activate()
        }
    }
}

enum FavoritesRotatorError: Error, LocalizedError {
    case notSignedIn
    case empty

    var errorDescription: String? {
        switch self {
        case .notSignedIn: return String(localized: "请先登录")
        case .empty: return String(localized: "收藏里还没有可用的壁纸")
        }
    }
}

/// Cycles through the user's favorites (`GET /v1/me/favorites`).
@MainActor
enum FavoritesRotator {
    static func applyNext(env: AppEnvironment, desktop: DesktopWallpaperManager) async throws {
        guard env.session.isLoggedIn else { throw FavoritesRotatorError.notSignedIn }
        var favorites: [Wallpaper] = []
        var cursor: String?
        repeat {
            let page = try await env.service.myCollection(.favorites, cursor: cursor)
            favorites.append(contentsOf: page.items.filter { $0.viewer.entitled })
            cursor = page.nextCursor
        } while cursor != nil && favorites.count < 200
        guard !favorites.isEmpty else { throw FavoritesRotatorError.empty }
        let currentIndex = favorites.firstIndex { $0.id == desktop.state.wallpaperId }
        let nextIndex = currentIndex.map { ($0 + 1) % favorites.count } ?? 0
        let downloaded = try await env.downloads.download(favorites[nextIndex])
        desktop.apply(downloaded)
    }
}
