import AppKit
import SwiftUI
import WallpaperKit

@main
struct WallpaperMacApp: App {
    static let mainWindowID = "main"

    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("壁纸", id: Self.mainWindowID) {
            MacRootView()
                .appEnvironment(appDelegate.env)
                .environmentObject(appDelegate.desktop)
        }
        .defaultSize(width: 1180, height: 780)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }

        Settings {
            SettingsView()
                .appEnvironment(appDelegate.env)
                .environmentObject(appDelegate.desktop)
        }

        MenuBarExtra("壁纸", systemImage: "photo.on.rectangle.angled") {
            MenuBarContent()
                .appEnvironment(appDelegate.env)
                .environmentObject(appDelegate.desktop)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    lazy var env = AppEnvironment()
    lazy var desktop = DesktopWallpaperManager()

    func applicationDidFinishLaunching(_ notification: Notification) {
        env.start()
        desktop.restore()
    }

    /// Keep running in the menu bar so video wallpapers keep playing.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        true
    }
}
