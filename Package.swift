// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Sightglass",
    platforms: [.macOS(.v27)],
    products: [
        .library(name: "SightglassEngine", targets: ["SightglassEngine"]),
        .executable(name: "sightglass", targets: ["sightglass"]),
        .executable(name: "sightglass-helper", targets: ["sightglass-helper"]),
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
            dependencies: ["CSightglassPrivate", "SightglassHelperKit"],
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("SystemConfiguration"),
            ]
        ),
        .target(
            name: "SightglassCLI",
            dependencies: ["SightglassEngine", "SightglassDeveloper", "SightglassNetwork", "SightglassPackages", "SightglassAI", "SightglassInsights",
                           "SightglassHistory"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .executableTarget(
            name: "sightglass",
            dependencies: ["SightglassCLI"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // Everything the menu bar app shows: status items, panels, window, view models.
        // A library so it can be tested without launching the app.
        .target(
            name: "SightglassUI",
            dependencies: ["SightglassEngine", "SightglassNetwork", "SightglassHistory", "SightglassDeveloper",
                           "SightglassPackages", "SightglassAI", "SightglassInsights", "SightglassHelperKit"],
            // The String Catalog lives with the code it translates; scripts/update-strings.sh keeps
            // it in step and scripts/make-app.sh compiles it into the app's main bundle, where
            // SwiftUI looks. Processing it here would need Xcode for every build.
            exclude: ["Resources/Localizable.xcstrings"],
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("SwiftUI")]
        ),
        // The menu bar app itself: only its entry point.
        .executableTarget(
            name: "SightglassApp",
            dependencies: ["SightglassUI"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "SightglassCLITests",
            dependencies: ["SightglassCLI", "SightglassEngine", "SightglassDeveloper", "SightglassPackages", "SightglassInsights"],
            // Expected command output, compared word for word by GoldenOutputTests.
            exclude: ["Golden"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // The app's models (what is on screen, as engine demand), apart from the view tests.
        .testTarget(
            name: "SightglassModelsTests",
            dependencies: ["SightglassUI", "SightglassEngine", "SightglassHistory", "SightglassInsights"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // The App Intents live in the app's executable target; their perform() is tested here.
        .testTarget(
            name: "SightglassAppTests",
            dependencies: ["SightglassApp", "SightglassUI", "SightglassEngine"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "SightglassUITests",
            dependencies: ["SightglassUI", "SightglassEngine"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "SightglassEngineTests",
            dependencies: ["SightglassEngine"],
            // Captured fixtures (`sightglass capture`), read from disk by the replay tests.
            exclude: ["Fixtures"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // History store: durable, exact history of vitals and per-owner use (SQLite).
        .target(
            name: "SightglassHistory",
            dependencies: ["SightglassEngine"],
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(
            name: "sightglass-history-bench",
            dependencies: ["SightglassHistory", "SightglassEngine"],
            path: "Sources/SightglassHistoryBench",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "SightglassHistoryTests",
            dependencies: ["SightglassHistory", "SightglassEngine"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // Developer runtime: git worktrees, coding-agent sessions and container runtimes.
        .target(
            name: "SightglassDeveloper",
            dependencies: ["SightglassEngine"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "SightglassDeveloperTests",
            dependencies: ["SightglassDeveloper", "SightglassEngine"],
            resources: [.copy("Fixtures")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // Network module: per-flow traffic by app and site, quality, speed, link, tunnel, public address.
        .target(
            name: "SightglassNetwork",
            dependencies: ["SightglassEngine", "SightglassHelperKit"],
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [.linkedFramework("SystemConfiguration"), .linkedFramework("CoreWLAN")]
        ),
        .testTarget(
            name: "SightglassNetworkTests",
            dependencies: ["SightglassNetwork", "SightglassEngine", "SightglassHelperKit"],
            exclude: ["Fixtures", "Golden"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // Packages and toolchains: package managers, shared caches, dependency folders, runtime versions.
        .target(
            name: "SightglassPackages",
            dependencies: ["SightglassEngine"],
            exclude: ["README.md"],
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [.linkedFramework("CoreServices")]
        ),
        .testTarget(
            name: "SightglassPackagesTests",
            dependencies: ["SightglassPackages", "SightglassEngine"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // AI module: local model servers, coding-tool usage, provider status.
        .target(
            name: "SightglassAI",
            dependencies: ["SightglassEngine", "SightglassDeveloper"],
            exclude: ["README.md"],
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .testTarget(
            name: "SightglassAITests",
            dependencies: ["SightglassAI", "SightglassEngine", "SightglassDeveloper"],
            exclude: ["Golden"],
            resources: [.copy("Fixtures")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // Insights: findings, alert rules, "why" cause chains, baseline marks and battery impact,
        // as deterministic rules over recorded history.
        .target(
            name: "SightglassInsights",
            dependencies: ["SightglassEngine", "SightglassHistory"],
            exclude: ["README.md"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "SightglassInsightsTests",
            dependencies: ["SightglassInsights", "SightglassHistory", "SightglassEngine"],
            exclude: ["Golden"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // The optional privileged helper (PRD 7.10, 11): its protocol, shared with the engine, and
        // the root daemon itself, which answers one read-only request.
        .target(
            name: "SightglassHelperKit",
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [.linkedFramework("Security")]
        ),
        .executableTarget(
            name: "sightglass-helper",
            dependencies: ["SightglassHelperKit"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "SightglassHelperKitTests",
            dependencies: ["SightglassHelperKit", "SightglassEngine"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
