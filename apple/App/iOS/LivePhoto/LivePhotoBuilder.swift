import AVFoundation
import CoreMedia
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A still image and a QuickTime movie that Photos pairs into one Live Photo.
struct LivePhotoPair: Sendable, Hashable {
    let imageURL: URL
    let videoURL: URL
    let identifier: String
}

enum LivePhotoError: Error, LocalizedError {
    case noVideoTrack
    case frameExtraction
    case imageWrite
    case videoWrite(String)

    var errorDescription: String? {
        switch self {
        case .noVideoTrack: return String(localized: "视频文件没有画面轨道")
        case .frameExtraction: return String(localized: "无法从视频中截取封面")
        case .imageWrite: return String(localized: "无法生成实况照片的封面")
        case let .videoWrite(reason): return String(localized: "无法生成实况照片视频：\(reason)")
        }
    }
}

/// Builds a Live Photo pair from a video:
///
/// - the still is a frame at the key-photo time, written as JPEG with the
///   asset identifier in the Apple maker note (key `17`);
/// - the movie is the video remuxed into `.mov` with
///   `com.apple.quicktime.content.identifier` in its QuickTime metadata and a
///   timed metadata track carrying `com.apple.quicktime.still-image-time`.
///
/// Photos links the two through that shared identifier when both are added with
/// `PHAssetCreationRequest` as `.photo` and `.pairedVideo`.
enum LivePhotoBuilder {
    static let contentIdentifierKey = "com.apple.quicktime.content.identifier"
    static let stillImageTimeKey = "com.apple.quicktime.still-image-time"
    static let makerAppleAssetIdentifierKey = "17"

    static func build(fromVideoAt videoURL: URL, outputDirectory: URL, identifier: String = UUID().uuidString) async throws -> LivePhotoPair {
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let asset = AVURLAsset(url: videoURL)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw LivePhotoError.noVideoTrack
        }
        let duration = try await asset.load(.duration)
        let seconds = duration.seconds.isFinite ? duration.seconds : 0
        let stillTime = CMTime(seconds: max(0, seconds / 2), preferredTimescale: 600)

        let imageURL = outputDirectory.appendingPathComponent(identifier).appendingPathExtension("jpg")
        let movieURL = outputDirectory.appendingPathComponent(identifier).appendingPathExtension("mov")
        try? FileManager.default.removeItem(at: imageURL)
        try? FileManager.default.removeItem(at: movieURL)

        let frame = try await extractFrame(from: asset, at: stillTime)
        try writeStill(frame, identifier: identifier, to: imageURL)
        try await writeMovie(asset: asset, track: track, stillTime: stillTime, identifier: identifier, to: movieURL)
        return LivePhotoPair(imageURL: imageURL, videoURL: movieURL, identifier: identifier)
    }

    // MARK: - Still

    static func extractFrame(from asset: AVAsset, at time: CMTime) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 30)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 30)
        do {
            return try await generator.image(at: time).image
        } catch {
            throw LivePhotoError.frameExtraction
        }
    }

    /// Maker-note dictionary that ties the still to the movie.
    static func makerAppleProperties(identifier: String) -> [String: Any] {
        [makerAppleAssetIdentifierKey: identifier]
    }

    static func writeStill(_ image: CGImage, identifier: String, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw LivePhotoError.imageWrite
        }
        let properties: [String: Any] = [
            kCGImagePropertyMakerAppleDictionary as String: makerAppleProperties(identifier: identifier),
            kCGImageDestinationLossyCompressionQuality as String: 0.92,
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw LivePhotoError.imageWrite }
    }

    // MARK: - Movie

    static func contentIdentifierItem(_ identifier: String) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.keySpace = .quickTimeMetadata
        item.key = contentIdentifierKey as NSString
        item.value = identifier as NSString
        item.dataType = "com.apple.metadata.datatype.UTF-8"
        return item
    }

    static func stillImageTimeItem() -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.keySpace = .quickTimeMetadata
        item.key = stillImageTimeKey as NSString
        item.value = NSNumber(value: Int8(0))
        item.dataType = "com.apple.metadata.datatype.int8"
        return item
    }

    static func makeStillImageTimeInput() throws -> AVAssetWriterInput {
        let specification: NSDictionary = [
            kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as NSString: "mdta/\(stillImageTimeKey)" as NSString,
            kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as NSString: "com.apple.metadata.datatype.int8" as NSString,
        ]
        var description: CMFormatDescription?
        let status = CMMetadataFormatDescriptionCreateWithMetadataSpecifications(
            allocator: kCFAllocatorDefault,
            metadataType: kCMMetadataFormatType_Boxed,
            metadataSpecifications: [specification] as CFArray,
            formatDescriptionOut: &description
        )
        guard status == noErr, let description else {
            throw LivePhotoError.videoWrite("metadata format \(status)")
        }
        let input = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: description)
        input.expectsMediaDataInRealTime = false
        return input
    }

    static func writeMovie(asset: AVAsset, track: AVAssetTrack, stillTime: CMTime, identifier: String, to url: URL) async throws {
        let formatDescriptions = try await track.load(.formatDescriptions)
        let transform = try await track.load(.preferredTransform)

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw LivePhotoError.videoWrite("reader output") }
        reader.add(output)

        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        writer.metadata = [contentIdentifierItem(identifier)]

        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: formatDescriptions.first)
        videoInput.expectsMediaDataInRealTime = false
        videoInput.transform = transform
        guard writer.canAdd(videoInput) else { throw LivePhotoError.videoWrite("video input") }
        writer.add(videoInput)

        let metadataInput = try makeStillImageTimeInput()
        let adaptor = AVAssetWriterInputMetadataAdaptor(assetWriterInput: metadataInput)
        guard writer.canAdd(metadataInput) else { throw LivePhotoError.videoWrite("metadata input") }
        writer.add(metadataInput)

        guard writer.startWriting() else {
            throw LivePhotoError.videoWrite(writer.error?.localizedDescription ?? "start")
        }
        guard reader.startReading() else {
            writer.cancelWriting()
            throw LivePhotoError.videoWrite(reader.error?.localizedDescription ?? "read")
        }
        writer.startSession(atSourceTime: .zero)

        // The single still-image-time sample goes first; its input is then finished
        // so the writer never waits on it while interleaving video.
        let group = AVTimedMetadataGroup(
            items: [stillImageTimeItem()],
            timeRange: CMTimeRange(start: stillTime, duration: CMTime(value: 1, timescale: 100))
        )
        try await waitUntilReady(metadataInput, writer: writer)
        guard adaptor.append(group) else {
            writer.cancelWriting()
            throw LivePhotoError.videoWrite(writer.error?.localizedDescription ?? "metadata")
        }
        metadataInput.markAsFinished()

        while let sample = output.copyNextSampleBuffer() {
            try await waitUntilReady(videoInput, writer: writer)
            guard videoInput.append(sample) else {
                reader.cancelReading()
                writer.cancelWriting()
                throw LivePhotoError.videoWrite(writer.error?.localizedDescription ?? "append")
            }
        }
        if reader.status == .failed {
            writer.cancelWriting()
            throw LivePhotoError.videoWrite(reader.error?.localizedDescription ?? "read")
        }
        videoInput.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw LivePhotoError.videoWrite(writer.error?.localizedDescription ?? "finish")
        }
    }

    private static func waitUntilReady(_ input: AVAssetWriterInput, writer: AVAssetWriter) async throws {
        var waited = 0
        while !input.isReadyForMoreMediaData {
            if writer.status == .failed || writer.status == .cancelled {
                throw LivePhotoError.videoWrite(writer.error?.localizedDescription ?? "writer")
            }
            waited += 1
            if waited > 5_000 { throw LivePhotoError.videoWrite("timeout") }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
    }

    // MARK: - Inspection (used by tests)

    static func makerAppleIdentifier(ofImageAt url: URL) -> String? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let maker = properties[kCGImagePropertyMakerAppleDictionary as String] as? [String: Any]
        else { return nil }
        // ImageIO pads maker-note strings to a fixed field size with non-printing
        // bytes, so keep only the identifier's own characters.
        if let value = maker[makerAppleAssetIdentifierKey] as? String {
            return sanitizedIdentifier(value)
        }
        return nil
    }

    static func sanitizedIdentifier(_ raw: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let scalars = raw.unicodeScalars.prefix { allowed.contains($0) }
        return String(String.UnicodeScalarView(scalars))
    }

    static func contentIdentifier(ofMovieAt url: URL) async throws -> String? {
        let asset = AVURLAsset(url: url)
        let metadata = try await asset.load(.metadata)
        let identifier = AVMetadataIdentifier(rawValue: "mdta/\(contentIdentifierKey)")
        let items = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: identifier)
        guard let item = items.first else { return nil }
        return try await item.load(.stringValue)
    }

    static func hasStillImageTimeTrack(movieAt url: URL) async throws -> Bool {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .metadata)
        return !tracks.isEmpty
    }
}
