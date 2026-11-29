import Foundation

/// Options read from the command line at launch, for testing and screenshots:
/// `--open <module>` opens a panel, `--pin` pins it, `--window` opens the main window,
/// `--range hour` starts graphs on the last hour.
enum LaunchOptions {
    static var initialRange: GraphRange {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "--range"), index + 1 < arguments.count else { return .live }
        return GraphRange(rawValue: arguments[index + 1]) ?? .live
    }
}
