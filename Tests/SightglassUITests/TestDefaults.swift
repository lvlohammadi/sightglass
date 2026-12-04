import Foundation
import Synchronization

/// Preferences domains made by tests. Each test run left about 70 files in ~/Library/Preferences
/// (over 10,000 on one Mac): the domains are emptied and their files deleted when the test process
/// exits, and because cfprefsd can write a file again just after that, each test process also
/// deletes the files earlier runs left: only test domains (a test prefix and a UUID in the name),
/// and only those untouched for 10 minutes, so a test process running alongside keeps its own.
enum TestDefaults {
    private static let names = Mutex<Set<String>>([])
    private static let setUp: Void = {
        sweepEarlierRuns()
        atexit { TestDefaults.removeAll() }
    }()

    /// `UserDefaults(suiteName:)`, removed at exit.
    static func suite(_ name: String) -> UserDefaults? {
        _ = setUp
        names.withLock { _ = $0.insert(name) }
        return UserDefaults(suiteName: name)
    }

    private static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences")
    }

    /// Empties each domain, then deletes its file: cfprefsd leaves an empty plist behind otherwise.
    static func removeAll() {
        for name in names.withLock({ $0 }) {
            UserDefaults.standard.removePersistentDomain(forName: name)
            CFPreferencesAppSynchronize(name as CFString)
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name + ".plist"))
        }
    }

    /// A test domain's file: a Sightglass test prefix (or one older tests used), a UUID, ".plist".
    static func isTestDomainFile(_ file: String) -> Bool {
        let uuid = "[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}"
        let pattern = "^(sightglass\\.tests?\\.[a-z.-]*|sightglass-tests-|refresh-|scan-folders-tests-|consent-|quality-|search-)" + uuid + "\\.plist$"
        return file.range(of: pattern, options: .regularExpression) != nil
    }

    private static func sweepEarlierRuns() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: folder.path) else { return }
        let cutoff = Date().addingTimeInterval(-600)
        for file in files where isTestDomainFile(file) {
            let url = folder.appendingPathComponent(file)
            guard let modified = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date, modified < cutoff else { continue }
            try? fm.removeItem(at: url)
        }
    }
}
