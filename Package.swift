// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "pixelplane",
    platforms: [.macOS(.v13)],
    targets: [
        .target(
            name: "PixelplaneCore",
            path: "Sources/PixelplaneCore"
        ),
        .executableTarget(
            name: "pixelplane",
            dependencies: ["PixelplaneCore"],
            path: "Sources/pixelplane"
        ),
        .testTarget(
            name: "PixelplaneCoreTests",
            dependencies: ["PixelplaneCore"],
            path: "Tests/PixelplaneCoreTests"
        ),
    ]
)
