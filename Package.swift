// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Bulles",
    platforms: [.macOS("26.0")],
    targets: [
        .target(name: "BullesCore"),
        .executableTarget(name: "Bulles", dependencies: ["BullesCore"]),
        .testTarget(name: "BullesCoreTests", dependencies: ["BullesCore"]),
    ]
)
