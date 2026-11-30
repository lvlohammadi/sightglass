import Foundation
import SightglassEngine

/// `--demo`: the app and the screenshot tool run on a fixed, invented data set instead of this
/// Mac (README screenshots, and for looking at the app without one's own figures). The engine
/// reads demo sources on a demo clock; every module store reads fixtures; nothing is recorded.
/// No name in the data set belongs to a real person, project, host or network.
enum DemoMode {
    static let isOn = ProcessInfo.processInfo.arguments.contains("--demo")
}

extension DemoMode {
    /// The demo Mac's internal drive: a year and a half of use, healthy. Its temperature is the
    /// one the demo thermal source reports for the SSD, so every screen says the same.
    static var drives: [DriveHealth] {
        [DriveHealth(id: "demo-internal", name: "Internal SSD", isInternal: true, interconnect: "Apple Fabric",
                     health: .measured(DiskHealth(model: "Internal SSD", wearFraction: 0.03, spareFraction: 1.0, spareThresholdFraction: 0.99,
                                                  temperatureCelsius: 41, powerOnHours: 4_812, powerCycles: 1_204, unsafeShutdowns: 9,
                                                  mediaErrors: 0, bytesWritten: 61_400_000_000_000, bytesRead: 88_900_000_000_000)))]
    }
}
