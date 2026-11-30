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
        // Fills a throwaway history for scripts/load.sh. Not shipped.
        .executableTarget(name: "StashSeed", dependencies: ["StashCore"]),
        // Fixtures/ holds a store written by an earlier release, for the migration test.
        .testTarget(name: "StashCoreTests", dependencies: ["StashCore"], resources: [.copy("Fixtures")]),
        .testTarget(name: "StashTests", dependencies: ["Stash"]),
    ]
)
