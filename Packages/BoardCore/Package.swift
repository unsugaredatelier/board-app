// swift-tools-version: 6.0
import PackageDescription

// Pure Swift logic with no Apple-only frameworks, so it builds and tests on Linux too.
let package = Package(
    name: "BoardCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "BoardCore", targets: ["BoardCore"]),
    ],
    targets: [
        .target(name: "BoardCore"),
        .testTarget(name: "BoardCoreTests", dependencies: ["BoardCore"]),
    ]
)
