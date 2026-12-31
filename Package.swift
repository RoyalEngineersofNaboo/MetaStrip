// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "MetaStrip",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MetaStrip", targets: ["MetaStrip"])
    ],
    targets: [
        .executableTarget(name: "MetaStrip"),
        .testTarget(name: "MetaStripTests", dependencies: ["MetaStrip"])
    ]
)
