import AVFoundation
import SwiftUI
import WallpaperKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Owns an `AVQueuePlayer` + `AVPlayerLooper` for a seamlessly looping clip.
@MainActor
final class LoopingPlayerModel: ObservableObject {
    let player = AVQueuePlayer()
    @Published private(set) var isReady = false
    @Published private(set) var failed = false
    private var looper: AVPlayerLooper?
    private var currentURL: String?

    func load(_ urlString: String, muted: Bool) async {
        player.isMuted = muted
        if currentURL == urlString, looper != nil {
            player.play()
            return
        }
        currentURL = urlString
        isReady = false
        failed = false
        do {
            let fileURL = try await MediaResolver.playableVideoURL(for: urlString)
            guard currentURL == urlString, !Task.isCancelled else { return }
            let item = AVPlayerItem(url: fileURL)
            player.removeAllItems()
            looper = AVPlayerLooper(player: player, templateItem: item)
            player.actionAtItemEnd = .advance
            player.play()
            isReady = true
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }

    func play() { player.play() }
    func pause() { player.pause() }

    func setMuted(_ muted: Bool) { player.isMuted = muted }
}

/// A muted (by default) looping video. Shows `posterURL` until playback is ready.
struct LoopingVideoView: View {
    let urlString: String
    var posterURL: String?
    var muted: Bool = true
    var gravity: AVLayerVideoGravity = .resizeAspectFill

    @StateObject private var model = LoopingPlayerModel()

    var body: some View {
        ZStack {
            if let posterURL, !model.isReady {
                RemoteImage(urlString: posterURL, maxPixelSize: 1600, contentMode: gravity == .resizeAspect ? .fit : .fill)
            }
            PlayerLayerView(player: model.player, gravity: gravity)
                .opacity(model.isReady ? 1 : 0)
            if model.failed {
                Label("视频加载失败", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .padding(8)
                    .background(.ultraThinMaterial, in: Capsule())
            }
        }
        .task(id: urlString) {
            await model.load(urlString, muted: muted)
        }
        .onChange(of: muted) { _, newValue in
            model.setMuted(newValue)
        }
        .onDisappear { model.pause() }
        .onAppear { if model.isReady { model.play() } }
    }
}

#if os(macOS)
final class PlayerLayerNSView: NSView {
    let playerLayer = AVPlayerLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = CALayer()
        layer?.addSublayer(playerLayer)
        playerLayer.frame = bounds
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }
}

struct PlayerLayerView: NSViewRepresentable {
    let player: AVPlayer
    var gravity: AVLayerVideoGravity

    func makeNSView(context: Context) -> PlayerLayerNSView {
        let view = PlayerLayerNSView(frame: .zero)
        view.playerLayer.player = player
        view.playerLayer.videoGravity = gravity
        return view
    }

    func updateNSView(_ view: PlayerLayerNSView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
        view.playerLayer.videoGravity = gravity
    }
}
#else
final class PlayerLayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer {
        // layerClass guarantees the type.
        layer as! AVPlayerLayer
    }
}

struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    var gravity: AVLayerVideoGravity

    func makeUIView(context: Context) -> PlayerLayerUIView {
        let view = PlayerLayerUIView()
        view.isUserInteractionEnabled = false
        view.playerLayer.player = player
        view.playerLayer.videoGravity = gravity
        return view
    }

    func updateUIView(_ view: PlayerLayerUIView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
        view.playerLayer.videoGravity = gravity
    }
}
#endif
