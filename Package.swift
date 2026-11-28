// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Sightglass",
    platforms: [.macOS(.v27)],
    products: [
        .library(name: "SightglassEngine", targets: ["SightglassEngine"]),
    ],
    targets: [
        .target(
            name: "SightglassEngine",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "SightglassEngineTests",
            dependencies: ["SightglassEngine"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
