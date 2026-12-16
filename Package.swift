// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PairSync",
    platforms: [
        .macOS("27.0")
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0")
    ],
    targets: [
        .executableTarget(
            name: "PairSync",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            path: "Sources"
        ),
        .testTarget(
            name: "PairSyncTests",
            dependencies: ["PairSync"],
            path: "Tests"
        )
    ]
)
