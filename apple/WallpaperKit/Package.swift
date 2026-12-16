// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "WallpaperKit",
    platforms: [
        .macOS(.v14),
        .iOS(.v17),
    ],
    products: [
        .library(name: "WallpaperKit", targets: ["WallpaperKit"]),
    ],
    targets: [
        .target(
            name: "WallpaperKit",
            path: "Sources/WallpaperKit"
        ),
        .testTarget(
            name: "WallpaperKitTests",
            dependencies: ["WallpaperKit"],
            path: "Tests/WallpaperKitTests"
        ),
    ],
    swiftLanguageVersions: [.v5]
)
