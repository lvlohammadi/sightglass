import Foundation

extension Bundle {
    /// Where every module's user-facing text is translated: the app bundle, whose
    /// `Localizable.xcstrings` (compiled into `.lproj` folders by `scripts/make-app.sh`) holds the
    /// strings of the app and of the engine and module targets. Found from the app itself, and
    /// from the command-line tool inside it (`Sightglass.app/Contents/Helpers/sightglass`).
    /// Outside an app bundle (tests, `swift run`) it is the main bundle, and text stays English.
    ///
    /// Use it as `String(localized: "…", bundle: .sightglass)` so `scripts/update-strings.sh`
    /// finds the string.
    public static let sightglass: Bundle = appBundle(containing: Bundle.main.bundleURL,
                                                     executable: Bundle.main.executableURL) ?? .main

    /// The nearest enclosing `.app` of a bundle or executable path.
    static func appBundle(containing url: URL, executable: URL?) -> Bundle? {
        if url.pathExtension == "app" { return Bundle(url: url) }
        var candidate = (executable ?? url).resolvingSymlinksInPath()
        for _ in 0..<4 {
            candidate.deleteLastPathComponent()
            if candidate.pathExtension == "app" { return Bundle(url: candidate) }
        }
        return nil
    }
}
