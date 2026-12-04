// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Bulles",
    platforms: [.macOS("26.0")],
    dependencies: [.package(path: "../roc/roc-ui")],
    targets: [
        .target(name: "BullesCore"),
        .executableTarget(name: "SessionIndex", dependencies: ["BullesCore"]),
        .executableTarget(name: "Bulles", dependencies: ["BullesCore", .product(name: "RocMetal", package: "roc-ui")]),
        .testTarget(name: "BullesCaptureTests", dependencies: ["Bulles"]),
        .testTarget(name: "BullesCoreTests", dependencies: ["BullesCore"]),
    ]
)
