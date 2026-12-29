// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "MTGCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "MTGCore", targets: ["MTGCore"])],
    targets: [
        .target(name: "MTGCore"),
        .testTarget(name: "MTGCoreTests", dependencies: ["MTGCore"]),
    ]
)
