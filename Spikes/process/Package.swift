// swift-tools-version: 6.4
import PackageDescription

// Throwaway M0 spike: per-process and developer data sources.
// Build: swift build -c release      Run: swift run -c release ProcessSpike [probe ...]
let package = Package(
    name: "ProcessSpike",
    platforms: [.macOS(.v27)],
    targets: [
        // Declarations of private (undocumented) C symbols only. No code.
        .target(name: "CPrivate"),
        .executableTarget(
            name: "ProcessSpike",
            dependencies: ["CPrivate"]
        ),
    ]
)
