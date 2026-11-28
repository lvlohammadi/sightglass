// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "HardwareSpike",
    platforms: [.macOS(.v27)],
    targets: [
        // Declarations for private symbols (IOHIDEventSystemClient, IOReport, SMC struct).
        .target(
            name: "CPrivate",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreFoundation"),
                .linkedLibrary("IOReport"),
            ]
        ),
        .executableTarget(
            name: "hwspike",
            dependencies: ["CPrivate"],
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("SystemConfiguration"),
            ]
        ),
    ]
)
