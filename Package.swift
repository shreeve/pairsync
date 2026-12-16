// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PairSync",
    platforms: [
        .macOS("27.0")
    ],
    targets: [
        .executableTarget(
            name: "PairSync",
            path: "Sources"
        ),
        .testTarget(
            name: "PairSyncTests",
            dependencies: ["PairSync"],
            path: "Tests"
        )
    ]
)
