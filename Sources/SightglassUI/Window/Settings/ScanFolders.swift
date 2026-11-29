import AppKit
import SwiftUI

/// The folders searched for worktrees and dependency folders (Settings › General › Scan
/// folders). Kept in the defaults with the home folder written as `~`, so an exported list
/// works on another Mac; read on every scan, so a change applies without a restart.
enum ScanFolders {
    static let key = "developer.scanFolders"
    static let defaultFolders = ["~/Developer"]

    /// The list as stored, home folder as `~`; the default until the user changes it.
    static func stored(_ defaults: UserDefaults = .standard) -> [String] {
        defaults.stringArray(forKey: key) ?? defaultFolders
    }

    /// The list as absolute paths, for the scanners.
    static func paths(_ defaults: UserDefaults = .standard) -> [String] {
        stored(defaults).map { expand($0) }
    }

    /// Adds a folder at the end; a folder already listed is not added twice.
    static func add(_ path: String, to defaults: UserDefaults = .standard) {
        let folder = abbreviate(path)
        var list = stored(defaults)
        guard !list.contains(where: { expand($0) == expand(folder) }) else { return }
        list.append(folder)
        defaults.set(list, forKey: key)
    }

    /// Removes a folder; an empty list is kept empty, not reset to the default.
    static func remove(_ path: String, from defaults: UserDefaults = .standard) {
        let list = stored(defaults).filter { expand($0) != expand(path) }
        defaults.set(list, forKey: key)
    }

    /// Back to `~/Developer` alone.
    static func reset(_ defaults: UserDefaults = .standard) { defaults.removeObject(forKey: key) }

    static func expand(_ path: String, home: String = NSHomeDirectory()) -> String {
        if path == "~" { return home }
        if path.hasPrefix("~/") { return home + path.dropFirst(1) }
        return path
    }

    static func abbreviate(_ path: String, home: String = NSHomeDirectory()) -> String {
        let trimmed = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
        if trimmed == home { return "~" }
        if trimmed.hasPrefix(home + "/") { return "~" + trimmed.dropFirst(home.count) }
        return trimmed
    }
}

/// Settings › General › Scan folders: the list, with Add… and a remove button per row.
struct ScanFoldersSettings: View {
    @State private var folders = ScanFolders.stored()

    var body: some View {
        SettingsGroup(title: String(localized: "Scan folders")) {
            if folders.isEmpty {
                Text("No folders. Worktrees are found only from running processes, and dependency folders are not searched.")
                    .font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text3)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                Hairline()
            }
            ForEach(folders, id: \.self) { folder in
                HStack {
                    Image(systemName: "folder").foregroundStyle(Tokens.Palette.text3)
                    Text(folder).font(Tokens.Typography.small).foregroundStyle(Tokens.Palette.text1)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button {
                        ScanFolders.remove(folder)
                        folders = ScanFolders.stored()
                    } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless)
                    .help("Stop searching this folder")
                    .accessibilityLabel(String(localized: "Remove \(folder)"))
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                Hairline()
            }
            AdaptiveRow(String(localized: "Searched for worktrees and dependency folders")) {
                Button("Add…") { addWithPanel() }
                Button("Default") {
                    ScanFolders.reset()
                    folders = ScanFolders.stored()
                }
                .disabled(folders == ScanFolders.defaultFolders)
            }
        }
    }

    private func addWithPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = String(localized: "Add")
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { ScanFolders.add(url.path) }
        folders = ScanFolders.stored()
    }
}
