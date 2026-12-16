import SwiftUI
import WallpaperKit

/// Desktop options in the macOS Settings window.
struct MacDesktopSettingsSection: View {
    @EnvironmentObject private var desktop: DesktopWallpaperManager
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var needsApproval = LaunchAtLogin.requiresApproval

    var body: some View {
        Section("桌面") {
            Toggle("登录时启动", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, enabled in
                    do {
                        try LaunchAtLogin.setEnabled(enabled)
                    } catch {
                        desktop.errorMessage = String(localized: "无法修改登录项：\(error.localizedDescription)")
                    }
                    launchAtLogin = LaunchAtLogin.isEnabled || LaunchAtLogin.requiresApproval
                    needsApproval = LaunchAtLogin.requiresApproval
                }
            if needsApproval {
                Button("在系统设置中允许登录项") { LaunchAtLogin.openSystemSettings() }
            }
            Toggle("使用电池时暂停动态壁纸", isOn: Binding(
                get: { desktop.state.pauseOnBattery },
                set: { desktop.setPauseOnBattery($0) }
            ))
            LabeledContent("当前桌面", value: desktop.state.title ?? String(localized: "未设置"))
            if desktop.state.mode == .video {
                HStack {
                    Button(desktop.state.userPaused ? "继续播放" : "暂停") { desktop.togglePause() }
                    Button("停止动态壁纸") { desktop.stopVideo() }
                }
            }
        }
    }
}
