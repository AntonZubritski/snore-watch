// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SnoreCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "SnoreCore", targets: ["SnoreCore"])],
    targets: [
        .target(name: "SnoreCore"),
        .testTarget(name: "SnoreCoreTests", dependencies: ["SnoreCore"])
    ]
)
