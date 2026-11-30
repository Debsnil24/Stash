// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Stash",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "StashCore", targets: ["StashCore"]),
        .executable(name: "Stash", targets: ["Stash"]),
    ],
    dependencies: [],
    targets: [
        .target(name: "StashCore"),
        .executableTarget(name: "Stash", dependencies: ["StashCore"]),
        .testTarget(name: "StashCoreTests", dependencies: ["StashCore"]),
        .testTarget(name: "StashTests", dependencies: ["Stash"]),
    ]
)
