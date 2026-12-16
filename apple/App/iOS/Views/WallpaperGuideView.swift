import SwiftUI
import WallpaperKit

/// iOS does not let apps set the wallpaper, so this walks the user through it.
struct WallpaperGuideView: View {
    let kind: WallpaperKind
    @Environment(\.dismiss) private var dismiss

    private var steps: [String] {
        var result = [
            String(localized: "打开「设置」，进入「墙纸」"),
            String(localized: "轻点「添加新墙纸」，选择「照片」"),
        ]
        if kind == .live {
            result.append(String(localized: "选中刚保存的实况照片，确认左下角的实况图标已打开"))
        } else {
            result.append(String(localized: "选中刚保存的图片，双指缩放调整位置"))
        }
        result.append(String(localized: "轻点「添加」，选择「设为墙纸组合」或「自定主屏幕」"))
        return result
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(steps.indices, id: \.self) { index in
                        HStack(alignment: .top, spacing: 12) {
                            Text("\(index + 1)")
                                .font(.headline)
                                .frame(width: 28, height: 28)
                                .background(Circle().fill(Color.accentColor.opacity(0.2)))
                            Text(steps[index])
                        }
                        .padding(.vertical, 4)
                    }
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("iOS 不允许 App 直接更换壁纸，需要在「设置」中手动完成。")
                        if kind == .live {
                            Text("实况照片壁纸在唤醒锁定屏幕时播放动效；低电量模式下不会播放。")
                        }
                    }
                }
            }
            .navigationTitle("设为壁纸")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
