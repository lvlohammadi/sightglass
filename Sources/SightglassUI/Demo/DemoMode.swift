import Foundation
import SightglassEngine

/// `--demo`: the app and the screenshot tool run on a fixed, invented data set instead of this
/// Mac (README screenshots, and for looking at the app without one's own figures). The engine
/// reads demo sources on a demo clock; every module store reads fixtures; nothing is recorded.
/// No name in the data set belongs to a real person, project, host or network.
enum DemoMode {
    static let isOn = ProcessInfo.processInfo.arguments.contains("--demo")
}
