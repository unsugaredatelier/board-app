// swift-tools-version: 6.0
import PackageDescription

// SwiftData models and operations. Apple platforms only.
let package = Package(
    name: "BoardData",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "BoardData", targets: ["BoardData"]),
    ],
    dependencies: [
        .package(path: "../BoardCore"),
    ],
    targets: [
        .target(
            name: "BoardData",
            dependencies: ["BoardCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "BoardDataTests",
            dependencies: ["BoardData", "BoardCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
