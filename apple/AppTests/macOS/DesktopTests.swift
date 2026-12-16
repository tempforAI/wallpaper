import CoreGraphics
import XCTest

/// `ScreenGeometry.swift` and `DesktopState.swift` are compiled into this
/// bundle directly (hostless test target, see project.yml).
final class ScreenGeometryTests: XCTestCase {
    func testAspectFillCoversContainerAndCentres() {
        let container = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let filled = ScreenGeometry.aspectFill(CGSize(width: 1080, height: 1920), in: container)
        XCTAssertEqual(filled.width, 1920, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(filled.height, 1080)
        XCTAssertEqual(filled.midX, container.midX, accuracy: 0.001)
        XCTAssertEqual(filled.midY, container.midY, accuracy: 0.001)
    }

    func testAspectFitStaysInside() {
        let container = CGRect(x: 100, y: 50, width: 1000, height: 1000)
        let fitted = ScreenGeometry.aspectFit(CGSize(width: 1600, height: 900), in: container)
        XCTAssertEqual(fitted.width, 1000, accuracy: 0.001)
        XCTAssertEqual(fitted.height, 562.5, accuracy: 0.001)
        XCTAssertTrue(container.insetBy(dx: -0.001, dy: -0.001).contains(fitted))
    }

    func testDegenerateSizesReturnContainer() {
        let container = CGRect(x: 0, y: 0, width: 800, height: 600)
        XCTAssertEqual(ScreenGeometry.aspectFill(.zero, in: container), container)
        XCTAssertEqual(ScreenGeometry.aspectFit(CGSize(width: 10, height: 0), in: container), container)
    }

    func testCropFraction() {
        let container = CGRect(x: 0, y: 0, width: 1600, height: 900)
        XCTAssertEqual(ScreenGeometry.cropFraction(CGSize(width: 16, height: 9), in: container), 0, accuracy: 0.0001)
        XCTAssertGreaterThan(ScreenGeometry.cropFraction(CGSize(width: 9, height: 16), in: container), 0.5)
    }

    func testDisplaySizeAppliesRotation() {
        let rotated = ScreenGeometry.displaySize(naturalSize: CGSize(width: 1920, height: 1080), transform: CGAffineTransform(rotationAngle: .pi / 2))
        XCTAssertEqual(rotated.width, 1080, accuracy: 0.5)
        XCTAssertEqual(rotated.height, 1920, accuracy: 0.5)
    }

    func testWindowChanges() {
        let changes = ScreenGeometry.windowChanges(current: [1, 2], wanted: [2, 3])
        XCTAssertEqual(changes.add, [3])
        XCTAssertEqual(changes.remove, [1])
    }
}

final class DesktopStateTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testRoundTrip() throws {
        let store = DesktopStateStore(fileURL: directory.appendingPathComponent("state.json"))
        XCTAssertEqual(store.load(), .empty, "missing file loads as empty")

        var state = DesktopState()
        state.mode = .video
        state.wallpaperId = "abc"
        state.title = "极光之夜"
        state.videoPath = "/tmp/video.mp4"
        state.imagePath = "/tmp/poster.jpg"
        state.displayIDs = [1, 7]
        state.userPaused = true
        state.pauseOnBattery = false
        state.updatedAt = Date(timeIntervalSince1970: 1_797_379_200)
        try store.save(state)

        XCTAssertEqual(store.load(), state)
    }

    func testCorruptFileLoadsAsEmpty() throws {
        let url = directory.appendingPathComponent("state.json")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: url)
        XCTAssertEqual(DesktopStateStore(fileURL: url).load(), .empty)
    }

    func testDisplayFilter() {
        var state = DesktopState()
        XCTAssertTrue(state.applies(toDisplay: 42))
        state.displayIDs = [1]
        XCTAssertTrue(state.applies(toDisplay: 1))
        XCTAssertFalse(state.applies(toDisplay: 42))
    }

    func testPlaybackRules() {
        var state = DesktopState()
        state.mode = .video
        XCTAssertTrue(state.shouldPlay(onBattery: false, lowPowerMode: false, anyWindowVisible: true))
        XCTAssertFalse(state.shouldPlay(onBattery: false, lowPowerMode: false, anyWindowVisible: false), "occluded")
        XCTAssertFalse(state.shouldPlay(onBattery: true, lowPowerMode: false, anyWindowVisible: true), "battery")
        XCTAssertFalse(state.shouldPlay(onBattery: false, lowPowerMode: true, anyWindowVisible: true), "low power")
        state.pauseOnBattery = false
        XCTAssertTrue(state.shouldPlay(onBattery: true, lowPowerMode: false, anyWindowVisible: true))
        state.userPaused = true
        XCTAssertFalse(state.shouldPlay(onBattery: false, lowPowerMode: false, anyWindowVisible: true))
        state.mode = .image
        state.userPaused = false
        XCTAssertFalse(state.shouldPlay(onBattery: false, lowPowerMode: false, anyWindowVisible: true))
    }

    func testPlayableVideoRequiresExistingFile() {
        var state = DesktopState()
        state.mode = .video
        state.videoPath = "/nope/video.mp4"
        XCTAssertNil(state.playableVideoURL(fileExists: { _ in false }))
        XCTAssertEqual(state.playableVideoURL(fileExists: { _ in true })?.path, "/nope/video.mp4")
    }
}
