import Foundation
import SightglassEngine
import SightglassPackages

/// Made-up data for previews, renders and tests. Paths are invented; nothing exists on disk.
enum PackagesPreviewData {
    static let now = Date(timeIntervalSince1970: 1_795_900_000)

    /// A size report, decoded because the type builds itself only from a disk walk.
    static func size(_ path: String, _ bytes: UInt64, linkedOutside: UInt64 = 0) -> SizeReport? {
        let json = """
        {"path":"\(path)","allocatedBytes":\(bytes),"kilobytes":\(bytes / 1024),
         "exclusiveBytes":{"state":"measured","value":\(bytes - linkedOutside)},"hardLinkedOutsideBytes":\(linkedOutside),
         "cloneSharedBytes":{"state":"measured","value":0},"logicalBytes":\(bytes),"files":1000,"directories":100,"symlinks":0,
         "unreadableCount":0,"unreadableSamples":[],"skippedMountPoints":[],"complete":true,"method":"preview"}
        """
        return try? JSONDecoder().decode(SizeReport.self, from: Data(json.utf8))
    }

    static func used(_ daysAgo: Double) -> LastUsed {
        LastUsed(date: .measured(now.addingTimeInterval(-daysAgo * 86_400)), evidence: .modification(path: "package-lock.json"))
    }

    static var update: PackagesUpdate {
        let tools = [
            DetectedTool(id: "npm", name: "npm", ecosystem: .javascript, executablePath: "/opt/homebrew/bin/npm",
                         version: .measured(DetectedVersion(version: "11.2.0", source: "npm --version")), evidence: []),
            DetectedTool(id: "pnpm", name: "pnpm", ecosystem: .javascript, executablePath: "/opt/homebrew/bin/pnpm",
                         version: .measured(DetectedVersion(version: "10.4.1", source: "pnpm --version")), evidence: []),
            DetectedTool(id: "pip", name: "pip", ecosystem: .python, executablePath: "/usr/local/bin/pip3",
                         version: .measured(DetectedVersion(version: "25.1", source: "pip --version")), evidence: []),
            DetectedTool(id: "cargo", name: "cargo", ecosystem: .rust, executablePath: "/Users/dev/.cargo/bin/cargo",
                         version: .unavailable("cargo --version timed out"), evidence: []),
        ]
        let caches = [
            SharedCache(id: "npm-cache", toolID: "npm", ecosystem: .javascript, name: "npm cache", kind: .downloadCache,
                        path: "/Users/dev/.npm/_cacache", locationSource: "default", size: size("/Users/dev/.npm/_cacache", 2_400_000_000),
                        cleanCommand: ToolCommand(executable: "npm", arguments: ["cache", "clean", "--force"], effect: "Empties npm's download cache")),
            SharedCache(id: "pnpm-store", toolID: "pnpm", ecosystem: .javascript, name: "pnpm store", kind: .packageStore,
                        path: "/Users/dev/Library/pnpm/store", locationSource: "default", size: size("/Users/dev/Library/pnpm/store", 5_100_000_000),
                        cleanCommand: ToolCommand(executable: "pnpm", arguments: ["store", "prune"], effect: "Removes unreferenced packages")),
            SharedCache(id: "cargo-registry", toolID: "cargo", ecosystem: .rust, name: "Cargo registry", kind: .downloadCache,
                        path: "/Users/dev/.cargo/registry", locationSource: "CARGO_HOME", size: size("/Users/dev/.cargo/registry", 900_000_000),
                        noCommandReason: "Cargo has no command that cleans its registry"),
        ]
        let folders = [
            DependencyFolder(path: "/Users/dev/shop/node_modules", kind: .nodeModules, projectPath: "/Users/dev/shop",
                             rebuildSource: RebuildSource(manifest: "package.json", lockfile: "pnpm-lock.yaml", toolID: "pnpm", rebuildHint: "pnpm install"),
                             installedBy: "pnpm", linkedStore: "/Users/dev/Library/pnpm/store",
                             size: size("/Users/dev/shop/node_modules", 820_000_000, linkedOutside: 700_000_000), lastUsed: used(1)),
            DependencyFolder(path: "/Users/dev/old-site/node_modules", kind: .nodeModules, projectPath: "/Users/dev/old-site",
                             rebuildSource: RebuildSource(manifest: "package.json", lockfile: "package-lock.json", toolID: "npm", rebuildHint: "npm ci"),
                             installedBy: "npm", linkedStore: nil, size: size("/Users/dev/old-site/node_modules", 640_000_000), lastUsed: used(212)),
            DependencyFolder(path: "/Users/dev/ml/.venv", kind: .pythonVirtualEnv, projectPath: "/Users/dev/ml",
                             rebuildSource: RebuildSource(manifest: "pyproject.toml", lockfile: "uv.lock", toolID: "uv", rebuildHint: "uv sync"),
                             installedBy: "uv", linkedStore: nil, size: size("/Users/dev/ml/.venv", 1_300_000_000), lastUsed: used(45)),
            DependencyFolder(path: "/Users/dev/tool/target", kind: .cargoTarget, projectPath: "/Users/dev/tool",
                             rebuildSource: RebuildSource(manifest: "Cargo.toml", lockfile: "Cargo.lock", toolID: "cargo", rebuildHint: "cargo build"),
                             installedBy: "cargo", linkedStore: nil, size: size("/Users/dev/tool/target", 3_200_000_000), lastUsed: used(9)),
        ]
        let toolchains = [
            Toolchain(managerID: "nvm", runtime: "node", ecosystem: .javascript, version: DetectedVersion(version: "24.15.0", source: "nvm"),
                      path: "/Users/dev/.nvm/versions/node/v24.15.0", executablePath: nil, isDefault: true,
                      size: size("/Users/dev/.nvm/versions/node/v24.15.0", 190_000_000), lastUsed: used(0)),
            Toolchain(managerID: "nvm", runtime: "node", ecosystem: .javascript, version: DetectedVersion(version: "18.20.4", source: "nvm"),
                      path: "/Users/dev/.nvm/versions/node/v18.20.4", executablePath: nil, isDefault: false,
                      size: size("/Users/dev/.nvm/versions/node/v18.20.4", 160_000_000), lastUsed: used(300),
                      uninstallCommand: ToolCommand(executable: "nvm", arguments: ["uninstall", "18.20.4"], effect: "Removes Node 18.20.4")),
        ]
        let jobs = [RunningJob(pid: 5100, toolID: "pnpm", ecosystem: .javascript, action: "install", commandLine: "pnpm install",
                               workingDirectory: "/Users/dev/shop", startedAt: now.addingTimeInterval(-40))]
        return PackagesUpdate(tools: tools, caches: caches, toolchains: toolchains, folders: folders, jobs: jobs,
                              summaries: PackagesScanner.summarize(tools: tools, caches: caches, folders: folders, toolchains: toolchains),
                              roots: ["/Users/dev"])
    }
}
