// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Sightglass",
    platforms: [.macOS(.v27)],
    products: [
        .library(name: "SightglassEngine", targets: ["SightglassEngine"]),
        .executable(name: "sightglass", targets: ["sightglass"]),
        // Named apart from the CLI: "Sightglass" and "sightglass" are the same path on a case-insensitive disk.
        .executable(name: "SightglassApp", targets: ["SightglassApp"]),
    ],
    targets: [
        // Declarations for private system interfaces (IOReport, HID sensors, SMC, responsible pid).
        .target(
            name: "CSightglassPrivate",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreFoundation"),
                .linkedLibrary("IOReport"),
            ]
        ),
        .target(
            name: "SightglassEngine",
            dependencies: ["CSightglassPrivate"],
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("SystemConfiguration"),
            ]
        ),
        .target(
            name: "SightglassCLI",
            dependencies: ["SightglassEngine"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .executableTarget(
            name: "sightglass",
            dependencies: ["SightglassCLI"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // The menu bar app. AppKit for the status items and panels, SwiftUI for their content.
        .executableTarget(
            name: "SightglassApp",
            dependencies: ["SightglassEngine"],
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("SwiftUI")]
        ),
        .testTarget(
            name: "SightglassCLITests",
            dependencies: ["SightglassCLI", "SightglassEngine"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "SightglassEngineTests",
            dependencies: ["SightglassEngine"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
