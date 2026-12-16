import AVFoundation
import WallpaperKit
import XCTest

/// `LivePhotoBuilder.swift` is compiled into this bundle directly (hostless).
final class LivePhotoBuilderTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testMakerAppleDictionaryUsesKey17() {
        let properties = LivePhotoBuilder.makerAppleProperties(identifier: "ABC")
        XCTAssertEqual(properties["17"] as? String, "ABC")
    }

    func testSanitizedIdentifierDropsPadding() {
        XCTAssertEqual(LivePhotoBuilder.sanitizedIdentifier("ABC-123\u{0}\u{0}  "), "ABC-123")
        XCTAssertEqual(LivePhotoBuilder.sanitizedIdentifier("6F9619FF-8B86-D011-B42D-00C04FC964FF"), "6F9619FF-8B86-D011-B42D-00C04FC964FF")
    }

    func testMetadataItems() {
        let content = LivePhotoBuilder.contentIdentifierItem("ID-1")
        XCTAssertEqual(content.keySpace, .quickTimeMetadata)
        XCTAssertEqual(content.key as? String, "com.apple.quicktime.content.identifier")
        XCTAssertEqual(content.stringValue, "ID-1")
        let still = LivePhotoBuilder.stillImageTimeItem()
        XCTAssertEqual(still.keySpace, .quickTimeMetadata)
        XCTAssertEqual(still.key as? String, "com.apple.quicktime.still-image-time")
        XCTAssertEqual(still.dataType, "com.apple.metadata.datatype.int8")
    }

    func testStillImageCarriesIdentifier() throws {
        let image = try XCTUnwrap(MockMedia.renderImage(seed: 3, width: 120, height: 200))
        let url = directory.appendingPathComponent("still.jpg")
        try LivePhotoBuilder.writeStill(image, identifier: "STILL-ID", to: url)
        XCTAssertEqual(LivePhotoBuilder.makerAppleIdentifier(ofImageAt: url), "STILL-ID")
    }

    func testBuildsPairedMovieWithSharedIdentifier() async throws {
        let source = directory.appendingPathComponent("source.mp4")
        try await MockVideoRenderer.render(seed: 11, width: 180, height: 320, duration: 1.5, fps: 12, to: source)

        let pair = try await LivePhotoBuilder.build(fromVideoAt: source, outputDirectory: directory, identifier: "PAIR-ID")

        XCTAssertEqual(pair.identifier, "PAIR-ID")
        XCTAssertTrue(FileManager.default.fileExists(atPath: pair.imageURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: pair.videoURL.path))
        XCTAssertEqual(pair.videoURL.pathExtension, "mov")
        XCTAssertEqual(LivePhotoBuilder.makerAppleIdentifier(ofImageAt: pair.imageURL), "PAIR-ID")
        let contentIdentifier = try await LivePhotoBuilder.contentIdentifier(ofMovieAt: pair.videoURL)
        XCTAssertEqual(contentIdentifier, "PAIR-ID")
        let hasStillTrack = try await LivePhotoBuilder.hasStillImageTimeTrack(movieAt: pair.videoURL)
        XCTAssertTrue(hasStillTrack)

        let asset = AVURLAsset(url: pair.videoURL)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(videoTracks.count, 1)
        let duration = try await asset.load(.duration)
        XCTAssertGreaterThan(duration.seconds, 1.0)
    }
}
