// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MistWall",
    platforms: [.macOS("26.0")],
    dependencies: [
        // MIT-licensed icon set (licenses/LICENSE-ICONS upstream); only the control panel uses it.
        .package(url: "https://github.com/kubai087/kubai-icons-swift", from: "0.28.2"),
    ],
    targets: [
        .target(name: "WallpaperCore"),
        .executableTarget(name: "MistWall", dependencies: [
            "WallpaperCore",
            .product(name: "KubaiIcons", package: "kubai-icons-swift"),
        ]),
        .executableTarget(name: "PlaybackProbe", dependencies: ["WallpaperCore"], path: "Tools/PlaybackProbe"),
        .testTarget(name: "WallpaperCoreTests", dependencies: ["WallpaperCore", "MistWall"], resources: [.copy("Fixtures")])
    ]
)
