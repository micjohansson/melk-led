// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MelkVisualSync",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "MelkVisualSync", targets: ["MelkVisualSync"])],
    targets: [
        .target(name: "SyncCore"),
        .executableTarget(name: "MelkVisualSync", dependencies: ["SyncCore"]),
        .testTarget(name: "SyncCoreTests", dependencies: ["SyncCore"]),
    ]
)
