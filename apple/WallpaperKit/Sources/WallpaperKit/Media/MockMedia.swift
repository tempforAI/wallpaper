import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Offline media for demo mode.
///
/// - `mock://gradient/<seed>?w=<width>&h=<height>` renders a generated gradient image.
/// - `mock://video/<seed>?w=<width>&h=<height>` renders a short seamless-looping H.264 video.
public enum MockMedia {
    public static let scheme = "mock"

    public struct Spec: Hashable, Sendable {
        public enum Kind: String, Sendable { case gradient, video }
        public var kind: Kind
        public var seed: Int
        public var width: Int
        public var height: Int
    }

    public static func imageURL(seed: Int, width: Int, height: Int) -> String {
        "mock://gradient/\(seed)?w=\(width)&h=\(height)"
    }

    public static func videoURL(seed: Int, width: Int, height: Int) -> String {
        "mock://video/\(seed)?w=\(width)&h=\(height)"
    }

    public static func isMock(_ url: URL) -> Bool {
        url.scheme?.lowercased() == scheme
    }

    public static func isMock(_ string: String) -> Bool {
        string.lowercased().hasPrefix(scheme + "://")
    }

    public static func parse(_ url: URL) -> Spec? {
        guard isMock(url),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.host,
              let kind = Spec.Kind(rawValue: host.lowercased())
        else { return nil }
        let seedString = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let seed = Int(seedString) else { return nil }
        let items = components.queryItems ?? []
        let width = items.first(where: { $0.name == "w" })?.value.flatMap { Int($0) } ?? 1080
        let height = items.first(where: { $0.name == "h" })?.value.flatMap { Int($0) } ?? 1920
        return Spec(kind: kind, seed: seed, width: max(16, min(width, 4096)), height: max(16, min(height, 4096)))
    }

    // MARK: - Images

    /// Renders the gradient for `seed`. `phase` (0...2π) animates the light orbs;
    /// the animation loops seamlessly over one full period.
    public static func renderImage(seed: Int, width: Int, height: Int, phase: Double = 0) -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        draw(in: context, width: width, height: height, seed: seed, phase: phase)
        return context.makeImage()
    }

    /// Renders a mock URL (image or the poster of a video) scaled so its longer side is at most `maxPixelSize`.
    public static func renderImage(for url: URL, maxPixelSize: Int) -> CGImage? {
        guard let spec = parse(url) else { return nil }
        let longest = max(spec.width, spec.height)
        let scale = maxPixelSize > 0 ? min(1, Double(maxPixelSize) / Double(longest)) : 1
        let width = max(1, Int((Double(spec.width) * scale).rounded()))
        let height = max(1, Int((Double(spec.height) * scale).rounded()))
        return renderImage(seed: spec.seed, width: width, height: height)
    }

    public static func writeJPEG(_ image: CGImage, to url: URL, quality: Double = 0.9) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw MockMediaError.encodingFailed
        }
        let options: [String: Any] = [kCGImageDestinationLossyCompressionQuality as String: quality]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw MockMediaError.encodingFailed }
    }

    /// Writes the asset behind a mock URL (image → JPEG, video → MP4) to `destination`.
    public static func materialize(_ url: URL, to destination: URL) async throws {
        guard let spec = parse(url) else { throw MockMediaError.invalidURL }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        switch spec.kind {
        case .gradient:
            guard let image = renderImage(seed: spec.seed, width: spec.width, height: spec.height) else {
                throw MockMediaError.encodingFailed
            }
            try writeJPEG(image, to: destination)
        case .video:
            let cached = try await MockVideoCache.shared.video(for: spec)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: cached, to: destination)
        }
    }

    // MARK: - Drawing

    static func draw(in context: CGContext, width: Int, height: Int, seed: Int, phase: Double) {
        var rng = SeededGenerator(seed: UInt64(bitPattern: Int64(seed)))
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let w = CGFloat(width)
        let h = CGFloat(height)

        let baseHue = Double.random(in: 0..<1, using: &rng)
        let top = color(hue: baseHue, saturation: 0.62, brightness: 0.95)
        let middle = color(hue: baseHue + 0.11, saturation: 0.72, brightness: 0.72)
        let bottom = color(hue: baseHue + 0.55, saturation: 0.55, brightness: 0.30)
        let colors = [top, middle, bottom] as CFArray
        let locations: [CGFloat] = [0, 0.55, 1]
        if let gradient = CGGradient(colorsSpace: space, colors: colors, locations: locations) {
            let angle = Double.random(in: 0..<(2 * Double.pi), using: &rng)
            let radius = Double(max(w, h)) * 0.6
            let cx = Double(w) / 2
            let cy = Double(h) / 2
            let start = CGPoint(x: cx + cos(angle) * radius, y: cy + sin(angle) * radius)
            let end = CGPoint(x: cx - cos(angle) * radius, y: cy - sin(angle) * radius)
            context.drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }

        let minSide = Double(min(w, h))
        for index in 0..<6 {
            let hue = baseHue + Double.random(in: -0.15...0.35, using: &rng)
            let baseX = Double.random(in: 0.05...0.95, using: &rng)
            let baseY = Double.random(in: 0.05...0.95, using: &rng)
            let radius = (0.18 + Double.random(in: 0...0.32, using: &rng)) * minSide
            let speed = Double(index % 3 + 1)
            let offset = Double(index) * 1.3
            let x = (baseX + 0.08 * sin(phase * speed + offset)) * Double(w)
            let y = (baseY + 0.06 * cos(phase * speed + offset)) * Double(h)
            let inner = color(hue: hue, saturation: 0.45, brightness: 1.0, alpha: 0.42)
            let outer = color(hue: hue, saturation: 0.45, brightness: 1.0, alpha: 0)
            let orbLocations: [CGFloat] = [0, 1]
            if let orb = CGGradient(colorsSpace: space, colors: [inner, outer] as CFArray, locations: orbLocations) {
                let center = CGPoint(x: x, y: y)
                context.drawRadialGradient(orb, startCenter: center, startRadius: 0, endCenter: center, endRadius: CGFloat(radius), options: [])
            }
        }
    }

    static func color(hue: Double, saturation: Double, brightness: Double, alpha: Double = 1) -> CGColor {
        var h = hue.truncatingRemainder(dividingBy: 1)
        if h < 0 { h += 1 }
        let s = min(max(saturation, 0), 1)
        let v = min(max(brightness, 0), 1)
        let sector = h * 6
        let i = Int(sector) % 6
        let f = sector - Double(Int(sector))
        let p = v * (1 - s)
        let q = v * (1 - f * s)
        let t = v * (1 - (1 - f) * s)
        let rgb: (Double, Double, Double)
        switch i {
        case 0: rgb = (v, t, p)
        case 1: rgb = (q, v, p)
        case 2: rgb = (p, v, t)
        case 3: rgb = (p, q, v)
        case 4: rgb = (t, p, v)
        default: rgb = (v, p, q)
        }
        return CGColor(srgbRed: CGFloat(rgb.0), green: CGFloat(rgb.1), blue: CGFloat(rgb.2), alpha: CGFloat(alpha))
    }
}

public enum MockMediaError: Error, LocalizedError {
    case invalidURL
    case encodingFailed
    case videoWriterFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return String(localized: "演示资源地址无效")
        case .encodingFailed: return String(localized: "生成演示图片失败")
        case .videoWriterFailed: return String(localized: "生成演示视频失败")
        }
    }
}

/// SplitMix64 — deterministic so the same seed always renders the same artwork.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed ^ 0x9E37_79B9_7F4A_7C15
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Renders mock videos with AVAssetWriter. Also used by tests that need a real video file.
public enum MockVideoRenderer {
    public static func render(seed: Int, width: Int, height: Int, duration: Double = 3, fps: Int = 24, to url: URL) async throws {
        // H.264 wants even dimensions.
        let width = max(16, width - width % 2)
        let height = max(16, height - height % 2)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: attributes)
        guard writer.canAdd(input) else { throw MockMediaError.videoWriterFailed("cannot add input") }
        writer.add(input)
        guard writer.startWriting() else {
            throw MockMediaError.videoWriterFailed(writer.error?.localizedDescription ?? "startWriting")
        }
        writer.startSession(atSourceTime: .zero)

        let frameCount = max(2, Int(duration * Double(fps)))
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

        for frame in 0..<frameCount {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            guard let pool = adaptor.pixelBufferPool else {
                throw MockMediaError.videoWriterFailed("no pixel buffer pool")
            }
            var pixelBuffer: CVPixelBuffer?
            let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixelBuffer)
            guard status == kCVReturnSuccess, let buffer = pixelBuffer else {
                throw MockMediaError.videoWriterFailed("pixel buffer \(status)")
            }
            _ = CVPixelBufferLockBaseAddress(buffer, [])
            if let context = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer),
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                space: space,
                bitmapInfo: bitmapInfo
            ) {
                let phase = Double(frame) / Double(frameCount) * 2 * Double.pi
                MockMedia.draw(in: context, width: width, height: height, seed: seed, phase: phase)
            }
            _ = CVPixelBufferUnlockBaseAddress(buffer, [])
            let time = CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(fps))
            guard adaptor.append(buffer, withPresentationTime: time) else {
                throw MockMediaError.videoWriterFailed(writer.error?.localizedDescription ?? "append")
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw MockMediaError.videoWriterFailed(writer.error?.localizedDescription ?? "finish")
        }
    }
}

/// Caches rendered mock videos on disk and coalesces concurrent renders.
public actor MockVideoCache {
    public static let shared = MockVideoCache()

    private var tasks: [MockMedia.Spec: Task<URL, Error>] = [:]
    private let directory: URL

    public init(directory: URL? = nil) {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        self.directory = directory ?? base.appendingPathComponent("MockMedia", isDirectory: true)
    }

    public func video(for spec: MockMedia.Spec) async throws -> URL {
        let destination = directory.appendingPathComponent("video-\(spec.seed)-\(spec.width)x\(spec.height).mp4")
        if FileManager.default.fileExists(atPath: destination.path) {
            return destination
        }
        if let task = tasks[spec] {
            return try await task.value
        }
        let directory = self.directory
        let task = Task.detached(priority: .utility) { () throws -> URL in
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let temporary = directory.appendingPathComponent(UUID().uuidString + ".mp4")
            try await MockVideoRenderer.render(seed: spec.seed, width: spec.width, height: spec.height, to: temporary)
            if FileManager.default.fileExists(atPath: destination.path) {
                try? FileManager.default.removeItem(at: temporary)
            } else {
                try FileManager.default.moveItem(at: temporary, to: destination)
            }
            return destination
        }
        tasks[spec] = task
        defer { tasks[spec] = nil }
        return try await task.value
    }
}

/// Resolves a remote, file or mock URL string to something AVPlayer can play.
public enum MediaResolver {
    public static func playableVideoURL(for string: String) async throws -> URL {
        guard let url = URL(string: string) else { throw MockMediaError.invalidURL }
        guard MockMedia.isMock(url) else { return url }
        guard let spec = MockMedia.parse(url), spec.kind == .video else { throw MockMediaError.invalidURL }
        return try await MockVideoCache.shared.video(for: spec)
    }
}
