// swift-tools-version: 6.4
import PackageDescription

// An independent accuracy check for Sightglass. It lives in its own package so the
// product's manifest is never touched; it depends on the product by path only to
// exercise the engine's public formatting and aggregation functions.
let package = Package(
    name: "SightglassVerification",
    platforms: [.macOS(.v27)],
    products: [
        .executable(name: "sightglass-verify", targets: ["sightglass-verify"]),
    ],
    dependencies: [
        .package(name: "Sightglass", path: ".."),
    ],
    targets: [
        // Reference-tool parsers, native counter readers, load generators and checks.
        .target(
            name: "VerifyKit",
            dependencies: [.product(name: "SightglassEngine", package: "Sightglass")],
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [.linkedFramework("IOKit")]
        ),
        .executableTarget(
            name: "sightglass-verify",
            dependencies: ["VerifyKit"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "VerifyKitTests",
            dependencies: ["VerifyKit"],
            exclude: ["Fixtures"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
