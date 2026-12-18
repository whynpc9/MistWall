// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MistWall",
    platforms: [.macOS("26.0")],
    targets: [
        .target(name: "WallpaperCore"),
        .executableTarget(name: "MistWall", dependencies: ["WallpaperCore"]),
        .executableTarget(name: "PlaybackProbe", dependencies: ["WallpaperCore"], path: "Tools/PlaybackProbe"),
        .testTarget(name: "WallpaperCoreTests", dependencies: ["WallpaperCore", "MistWall"], resources: [.copy("Fixtures")])
    ]
)
