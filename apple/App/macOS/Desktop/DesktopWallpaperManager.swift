import AppKit
import AVFoundation
import Combine
import WallpaperKit

struct ScreenChoice: Identifiable, Hashable {
    let id: UInt32
    let name: String
}

/// Sets still desktop pictures through `NSWorkspace` and plays video
/// wallpapers in one borderless desktop-level window per screen.
///
/// Video pauses when the user asks, on battery (optional), in Low Power Mode
/// and when every wallpaper window is fully covered. Windows are rebuilt when
/// screens change, and the last wallpaper is restored at launch.
@MainActor
final class DesktopWallpaperManager: ObservableObject {
    @Published private(set) var state: DesktopState
    @Published private(set) var isPlaying = false
    @Published var errorMessage: String?

    private let store: DesktopStateStore
    private let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?
    private var windows: [UInt32: VideoWallpaperWindow] = [:]
    private var observers: [NSObjectProtocol] = []
    private var powerTimer: Timer?
    private var onBattery = PowerSource.isOnBattery
    private var restored = false

    init(store: DesktopStateStore = DesktopStateStore()) {
        self.store = store
        self.state = store.load()
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.actionAtItemEnd = .advance
        observe()
    }

    // MARK: - Public API

    /// Re-creates the video wallpaper saved by the previous launch.
    func restore() {
        guard !restored else { return }
        restored = true
        if state.mode == .video {
            if let url = state.playableVideoURL() {
                startVideo(url: url)
            } else {
                state.mode = .none
                persist()
            }
        }
    }

    /// Sets a still image (static or dynamic HEIC) as the desktop picture.
    /// - Parameter displayIDs: screens to change; `nil` for all.
    func setImage(_ url: URL, wallpaperId: String?, title: String?, displayIDs: [UInt32]? = nil) {
        stopVideo()
        do {
            try applyDesktopImage(url, displayIDs: displayIDs)
            state.mode = .image
            state.wallpaperId = wallpaperId
            state.title = title
            state.imagePath = url.path
            state.videoPath = nil
            state.displayIDs = displayIDs
            state.updatedAt = Date()
            persist()
        } catch {
            errorMessage = String(localized: "设置桌面失败：\(error.localizedDescription)")
        }
    }

    /// Plays `videoURL` behind the desktop icons. `posterURL` also becomes the
    /// desktop picture so Mission Control and the login screen look right.
    func setVideo(_ videoURL: URL, posterURL: URL?, wallpaperId: String?, title: String?, displayIDs: [UInt32]? = nil) {
        if let posterURL {
            try? applyDesktopImage(posterURL, displayIDs: displayIDs)
        }
        state.mode = .video
        state.wallpaperId = wallpaperId
        state.title = title
        state.imagePath = posterURL?.path
        state.videoPath = videoURL.path
        state.displayIDs = displayIDs
        state.userPaused = false
        state.updatedAt = Date()
        persist()
        startVideo(url: videoURL)
    }

    /// Applies a downloaded wallpaper the way its kind needs.
    func apply(_ downloaded: DownloadedWallpaper, displayIDs: [UInt32]? = nil) {
        if downloaded.kind == .live, let video = downloaded.videoURL {
            setVideo(video, posterURL: downloaded.posterURL, wallpaperId: downloaded.wallpaperId, title: downloaded.title, displayIDs: displayIDs)
        } else if let image = downloaded.imageURL {
            setImage(image, wallpaperId: downloaded.wallpaperId, title: downloaded.title, displayIDs: displayIDs)
        } else {
            errorMessage = String(localized: "这张壁纸没有可用的文件")
        }
    }

    /// Stops the video wallpaper and leaves the poster as the desktop picture.
    func stopVideo() {
        looper?.disableLooping()
        looper = nil
        player.pause()
        player.removeAllItems()
        for window in windows.values { window.orderOut(nil) }
        windows.removeAll()
        isPlaying = false
        if state.mode == .video {
            state.mode = state.imagePath == nil ? .none : .image
            state.videoPath = nil
            persist()
        }
    }

    func togglePause() {
        state.userPaused.toggle()
        persist()
        updatePlayback()
    }

    func setPauseOnBattery(_ enabled: Bool) {
        state.pauseOnBattery = enabled
        persist()
        updatePlayback()
    }

    var hasVideo: Bool { state.mode == .video && !windows.isEmpty }

    /// Screens for the "apply to" menu.
    var screens: [ScreenChoice] {
        NSScreen.screens.compactMap { screen -> ScreenChoice? in
            guard let id = screen.displayID else { return nil }
            return ScreenChoice(id: id, name: screen.localizedName)
        }
    }

    // MARK: - Still images

    private func applyDesktopImage(_ url: URL, displayIDs: [UInt32]?) throws {
        let options: [NSWorkspace.DesktopImageOptionKey: Any] = [
            .imageScaling: NSNumber(value: NSImageScaling.scaleProportionallyUpOrDown.rawValue),
            .allowClipping: NSNumber(value: true),
        ]
        var applied = 0
        for screen in NSScreen.screens {
            guard let id = screen.displayID else { continue }
            if let displayIDs, !displayIDs.contains(id) { continue }
            try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: options)
            applied += 1
        }
        if applied == 0, let main = NSScreen.main {
            try NSWorkspace.shared.setDesktopImageURL(url, for: main, options: options)
        }
    }

    // MARK: - Video

    private func startVideo(url: URL) {
        looper?.disableLooping()
        player.removeAllItems()
        let item = AVPlayerItem(url: url)
        looper = AVPlayerLooper(player: player, templateItem: item)
        rebuildWindows()
        updatePlayback()
    }

    /// Creates, moves or closes windows so each wanted screen has exactly one.
    private func rebuildWindows() {
        guard state.mode == .video, looper != nil else { return }
        var screensByID: [UInt32: NSScreen] = [:]
        for screen in NSScreen.screens {
            if let id = screen.displayID, state.applies(toDisplay: id) {
                screensByID[id] = screen
            }
        }
        let changes = ScreenGeometry.windowChanges(current: Set(windows.keys), wanted: Set(screensByID.keys))
        for id in changes.remove {
            windows[id]?.orderOut(nil)
            windows[id] = nil
        }
        for (id, screen) in screensByID {
            if let window = windows[id] {
                window.fit(to: screen)
            } else {
                let window = VideoWallpaperWindow(screen: screen, displayID: id, player: player)
                windows[id] = window
                window.orderFront(nil)
            }
        }
        updatePlayback()
    }

    private var anyWindowVisible: Bool {
        windows.values.contains { $0.occlusionState.contains(.visible) }
    }

    private func updatePlayback() {
        let play = state.shouldPlay(
            onBattery: onBattery,
            lowPowerMode: PowerSource.isLowPowerMode,
            anyWindowVisible: windows.isEmpty ? false : (anyWindowVisible || !hasReportedOcclusion)
        )
        if play {
            if player.rate == 0 { player.play() }
        } else if player.rate != 0 {
            player.pause()
        }
        isPlaying = play
    }

    /// Occlusion is only reported after a window has been on screen once.
    private var hasReportedOcclusion = false

    // MARK: - Observation

    private func observe() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.rebuildWindows() }
        })
        observers.append(center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] note in
            let isWallpaperWindow = note.object is VideoWallpaperWindow
            Task { @MainActor [weak self] in
                guard let self, isWallpaperWindow else { return }
                self.hasReportedOcclusion = true
                self.updatePlayback()
            }
        })
        observers.append(center.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.updatePlayback() }
        })
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.onBattery = PowerSource.isOnBattery
                self.rebuildWindows()
            }
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.updatePlayback() }
        })
        // IOKit power-source notifications need a C callback; polling is enough here.
        powerTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let battery = PowerSource.isOnBattery
                if battery != self.onBattery {
                    self.onBattery = battery
                    self.updatePlayback()
                }
            }
        }
    }

    private func persist() {
        do {
            try store.save(state)
        } catch {
            errorMessage = String(localized: "无法保存桌面设置：\(error.localizedDescription)")
        }
    }
}
