import Foundation

/// What is on the desktop, persisted so a video wallpaper comes back after relaunch.
/// Pure value type with no AppKit dependency (unit-tested).
struct DesktopState: Codable, Equatable {
    enum Mode: String, Codable {
        case none
        case image
        case video
    }

    var mode: Mode = .none
    var wallpaperId: String?
    var title: String?
    /// Absolute path of the still image (image mode) or the poster (video mode).
    var imagePath: String?
    /// Absolute path of the looping video (video mode).
    var videoPath: String?
    /// `CGDirectDisplayID`s the wallpaper applies to; `nil` means every screen.
    var displayIDs: [UInt32]?
    /// Set by the user from the menu bar; independent of automatic pauses.
    var userPaused: Bool = false
    var pauseOnBattery: Bool = true
    var updatedAt: Date = Date()

    static let empty = DesktopState()

    func applies(toDisplay id: UInt32) -> Bool {
        guard let displayIDs else { return true }
        return displayIDs.contains(id)
    }

    /// The video file to play, if this state describes a usable video wallpaper.
    func playableVideoURL(fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> URL? {
        guard mode == .video, let videoPath, fileExists(videoPath) else { return nil }
        return URL(fileURLWithPath: videoPath)
    }

    /// Whether video should be playing given the current conditions.
    func shouldPlay(onBattery: Bool, lowPowerMode: Bool, anyWindowVisible: Bool) -> Bool {
        guard mode == .video, !userPaused, anyWindowVisible else { return false }
        if lowPowerMode { return false }
        if pauseOnBattery && onBattery { return false }
        return true
    }
}

/// Reads and writes `DesktopState` as JSON. Unreadable files yield `.empty`.
struct DesktopStateStore {
    let fileURL: URL

    static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Desktop", isDirectory: true).appendingPathComponent("desktop-state.json")
    }

    init(fileURL: URL = DesktopStateStore.defaultURL) {
        self.fileURL = fileURL
    }

    func load() -> DesktopState {
        guard let data = try? Data(contentsOf: fileURL) else { return .empty }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(DesktopState.self, from: data)) ?? .empty
    }

    func save(_ state: DesktopState) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(state).write(to: fileURL, options: .atomic)
    }
}
