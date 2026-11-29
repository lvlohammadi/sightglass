import Foundation

/// npm, pnpm, Yarn (classic and Berry), Bun, Deno and Corepack, and Node versions under nvm, fnm, Volta, mise and asdf.
public struct JavaScriptAdapter: EcosystemAdapter {
    /// The ecosystem this adapter covers.
    public let ecosystem = Ecosystem.javascript

    /// Creates the adapter.
    public init() {}

    public func inspect(_ env: MachineEnvironment) -> AdapterFindings {
        var f = AdapterFindings()
        let nvm = nvmToolchains(env)
        f.toolchains += nvm.toolchains
        f.toolchains += fnmToolchains(env)
        f.toolchains += voltaToolchains(env)
        f.toolchains += env.managerFolderToolchains(manager: "mise", runtime: "node", ecosystem: .javascript,
            base: env.location(variables: ["MISE_DATA_DIR"], default: env.home(".local/share/mise")).path,
            relative: "installs/node", binary: "bin/node", uninstall: { exe, version in
                ToolCommand(executable: exe, arguments: ["uninstall", "node@\(version)"],
                            effect: "Removes Node \(version) installed by mise")
            }, managerExecutable: "mise")
        f.toolchains += env.managerFolderToolchains(manager: "asdf", runtime: "node", ecosystem: .javascript,
            base: env.location(variables: ["ASDF_DATA_DIR"], default: env.home(".asdf")).path,
            relative: "installs/nodejs", binary: "bin/node", uninstall: { exe, version in
                ToolCommand(executable: exe, arguments: ["uninstall", "nodejs", version],
                            effect: "Removes Node \(version) installed by asdf")
            }, managerExecutable: "asdf")

        // A GUI app has a short PATH; nvm's default version is where `node` would come from in a shell.
        let extra = nvm.defaultBin.map { [$0] } ?? []
        let node = env.which("node", extraFolders: extra)
        if let t = env.tool(id: "node", name: "Node.js", ecosystem: .javascript, executable: node, version: {
            env.toolchainVersion(of: node, in: f.toolchains) ?? node.flatMap { env.commandVersion($0) }
        }) { f.tools.append(t) }

        let npm = env.which("npm", extraFolders: extra)
        let npmTool = env.tool(id: "npm", name: "npm", ecosystem: .javascript, executable: npm, version: {
            npm.flatMap { env.packageVersion(ofExecutable: $0, packageName: "npm") }
        })
        if let npmTool { f.tools.append(npmTool) }

        let pnpm = env.which("pnpm", extraFolders: extra)
        let pnpmTool = env.tool(id: "pnpm", name: "pnpm", ecosystem: .javascript, executable: pnpm, version: {
            pnpm.flatMap { env.packageVersion(ofExecutable: $0, packageName: "pnpm") ?? env.commandVersion($0) }
        })
        if let pnpmTool { f.tools.append(pnpmTool) }

        let yarn = env.which("yarn", extraFolders: extra)
        if let t = env.tool(id: "yarn", name: "Yarn", ecosystem: .javascript, executable: yarn, version: {
            yarn.flatMap { env.packageVersion(ofExecutable: $0, packageName: "yarn") ?? env.commandVersion($0) }
        }) { f.tools.append(t) }

        let corepack = env.which("corepack", extraFolders: extra)
        if let t = env.tool(id: "corepack", name: "Corepack", ecosystem: .javascript, executable: corepack, version: {
            corepack.flatMap { env.packageVersion(ofExecutable: $0, packageName: "corepack") }
        }) { f.tools.append(t) }

        let bunHome = env.location(variables: ["BUN_INSTALL"], default: env.home(".bun")).path
        let bun = env.which("bun", extraFolders: [join(bunHome, "bin")])
        if let t = env.tool(id: "bun", name: "Bun", ecosystem: .javascript, executable: bun, version: {
            bun.flatMap { env.commandVersion($0) }
        }) { f.tools.append(t) }

        let denoHome = env.location(variables: ["DENO_INSTALL"], default: env.home(".deno")).path
        let deno = env.which("deno", extraFolders: [join(denoHome, "bin")])
        if let t = env.tool(id: "deno", name: "Deno", ecosystem: .javascript, executable: deno, version: {
            deno.flatMap { env.commandVersion($0) }
        }) { f.tools.append(t) }

        // npm: the download cache and the npx install cache share one base folder.
        let npmBase = env.location(variables: ["npm_config_cache", "NPM_CONFIG_CACHE"], default: env.home(".npm"))
        let npmMajor = npmTool?.version.value.map { VersionText.components($0.version).first ?? 0 } ?? 0
        let npmPath = npm.map { [($0 as NSString).deletingLastPathComponent] } ?? []
        if var c = env.cache(id: "npm.cache", tool: "npm", ecosystem: .javascript, name: "npm download cache", kind: .downloadCache,
                             at: (join(npmBase.path, "_cacache"), npmBase.source),
                             clean: npm.map { .resolved($0, ["cache", "clean", "--force"],
                                effect: "Deletes npm's download cache (_cacache); npm downloads packages again when it needs them") }
                                ?? .none("npm is not installed, so its own clean-up command cannot run")) {
            c.cleanCommand?.searchPath = npmPath
            f.caches.append(c)
        }
        let npxClean: CleanSpec = if let npm, npmMajor >= 11 {
            .resolved(npm, ["cache", "npx", "rm"], effect: "Removes every package npx installed for one-off runs")
        } else {
            .none(npm == nil ? "npm is not installed" : "This npm has no `npm cache npx rm`; it arrived in npm 11")
        }
        if var c = env.cache(id: "npm.npx", tool: "npm", ecosystem: .javascript, name: "npx installs", kind: .downloadCache,
                             at: (join(npmBase.path, "_npx"), npmBase.source), clean: npxClean) {
            c.cleanCommand?.searchPath = npmPath
            f.caches.append(c)
        }

        f.caches += pnpmStores(env, pnpm: pnpm, version: pnpmTool?.version.value?.version)
        let xdgCache = env.location(variables: ["XDG_CACHE_HOME"], default: env.home("Library/Caches")).path
        if let c = env.cache(id: "pnpm.metadata", tool: "pnpm", ecosystem: .javascript, name: "pnpm metadata cache",
                             kind: .downloadCache, at: (join(xdgCache, "pnpm"), "default location"),
                             clean: .none("pnpm has no command that clears its whole metadata cache; it is rebuilt from the registry")) {
            f.caches.append(c)
        }
        let yarnClassic = env.location(variables: ["YARN_CACHE_FOLDER"], default: env.home("Library/Caches/Yarn"))
        if let c = env.cache(id: "yarn.cache", tool: "yarn", ecosystem: .javascript, name: "Yarn classic cache", kind: .downloadCache,
                             at: yarnClassic, clean: .tool("yarn", ["cache", "clean"], effect: "Deletes Yarn's download cache")) {
            f.caches.append(c)
        }
        if let c = env.cache(id: "yarn.berry", tool: "yarn", ecosystem: .javascript, name: "Yarn Berry global cache",
                             kind: .downloadCache, at: (env.home(".yarn/berry/cache"), "default location"),
                             clean: .none("Yarn Berry clears its global cache only from inside a project (`yarn cache clean --mirror`)")) {
            f.caches.append(c)
        }
        let bunCache = env.location(variables: ["BUN_INSTALL_CACHE_DIR"], default: join(bunHome, "install/cache"))
        if let c = env.cache(id: "bun.cache", tool: "bun", ecosystem: .javascript, name: "Bun install cache", kind: .packageStore,
                             at: bunCache, clean: bun.map { .resolved($0, ["pm", "cache", "rm"],
                                effect: "Deletes Bun's global install cache; projects that cloned from it keep their files") }
                                ?? .none("bun is not installed")) {
            f.caches.append(c)
        }
        let denoDir = env.location(variables: ["DENO_DIR"], default: env.home("Library/Caches/deno"))
        if let c = env.cache(id: "deno.cache", tool: "deno", ecosystem: .javascript, name: "Deno cache", kind: .downloadCache,
                             at: denoDir, clean: deno.map { .resolved($0, ["clean"], effect: "Deletes Deno's global cache") }
                                ?? .none("deno is not installed")) {
            f.caches.append(c)
        }
        let corepackHome = env.location(variables: ["COREPACK_HOME"], default: env.home(".cache/node/corepack"))
        if let c = env.cache(id: "corepack.cache", tool: "corepack", ecosystem: .javascript, name: "Corepack package managers",
                             kind: .toolchains, at: corepackHome,
                             clean: corepack.map { .resolved($0, ["cache", "clean"], effect: "Deletes the package-manager versions Corepack downloaded") }
                                ?? .none("corepack is not installed")) {
            f.caches.append(c)
        }
        if let c = env.cache(id: "node-gyp.headers", tool: "node", ecosystem: .javascript, name: "node-gyp headers",
                             kind: .buildCache, at: (env.home("Library/Caches/node-gyp"), "default location"),
                             clean: .none("node-gyp has no offline clean-up command; it downloads headers again when needed")) {
            f.caches.append(c)
        }
        if let c = env.cache(id: "nvm.cache", tool: "nvm", ecosystem: .javascript, name: "nvm download cache",
                             kind: .downloadCache, at: (join(nvm.base, ".cache"), "NVM_DIR or default location"),
                             clean: .none("`nvm cache clear` is a shell function and cannot run outside your shell")) {
            f.caches.append(c)
        }
        if let c = env.cache(id: "prisma.engines", tool: "prisma", ecosystem: .javascript, name: "Prisma engines",
                             kind: .buildCache, at: (env.home(".cache/prisma"), "default location"),
                             clean: .none("Prisma has no command to clear downloaded engines")) {
            f.caches.append(c)
        }
        return f
    }

    // MARK: pnpm

    /// The store layout version each pnpm major uses.
    static func pnpmStoreVersion(forMajor major: Int) -> String? {
        switch major {
        case 7, 8, 9: "v3"
        case 10...: "v\(major)"
        default: nil
        }
    }

    private func pnpmStores(_ env: MachineEnvironment, pnpm: String?, version: String?) -> [SharedCache] {
        var bases: [(String, String)] = []
        if let configured = env.variable("npm_config_store_dir") ?? env.variable("PNPM_STORE_DIR") {
            bases.append((env.expandTilde(configured), "npm_config_store_dir"))
        }
        if let text = env.text(env.home(".npmrc")) {
            for line in text.split(separator: "\n") {
                let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                if parts.count == 2, parts[0] == "store-dir" { bases.append((env.expandTilde(parts[1]), "~/.npmrc store-dir")) }
            }
        }
        let dataHome = env.location(variables: ["XDG_DATA_HOME"], default: "").path
        if !dataHome.isEmpty { bases.append((join(dataHome, "pnpm/store"), "XDG_DATA_HOME")) }
        bases += [(env.home("Library/pnpm/store"), "default location"), (env.home(".local/share/pnpm/store"), "default location"),
                  (env.home(".pnpm-store"), "default location")]
        let current = version.flatMap { VersionText.components($0).first }.flatMap(Self.pnpmStoreVersion)
        var seen = Set<String>()
        var stores: [SharedCache] = []
        for (base, source) in bases {
            // A base holds one folder per store layout (v3, v10, v11…).
            let layouts = env.children(base).filter { $0.first == "v" && Int($0.dropFirst()) != nil }
            for layout in layouts {
                let path = join(base, layout)
                guard let canonical = env.canonical(path), seen.insert(canonical).inserted else { continue }
                let clean: CleanSpec
                if let pnpm, layout == current {
                    clean = .resolved(pnpm, ["store", "prune"],
                        effect: "Removes packages that no project references any more from pnpm's \(layout) store")
                } else if pnpm == nil {
                    clean = .none("pnpm is not installed, so its own clean-up command cannot run")
                } else {
                    clean = .none("This \(layout) store belongs to another pnpm version; `pnpm store prune` only prunes the store of the pnpm that runs it (\(current ?? "unknown"))")
                }
                if var c = env.cache(id: "pnpm.store.\(layout)", tool: "pnpm", ecosystem: .javascript, name: "pnpm store \(layout)",
                                     kind: .packageStore, at: (path, source), clean: clean) {
                    if let pnpm { c.cleanCommand?.searchPath = [(pnpm as NSString).deletingLastPathComponent] }
                    stores.append(c)
                }
            }
        }
        return stores
    }

    // MARK: Node version managers

    struct NVMResult {
        var base: String
        var toolchains: [Toolchain]
        var defaultBin: String?
    }

    func nvmToolchains(_ env: MachineEnvironment) -> NVMResult {
        let base = env.location(variables: ["NVM_DIR"], default: env.home(".nvm")).path
        let folders = env.versionFolders(in: join(base, "versions/node")) { name in
            name.hasPrefix("v") ? VersionText.first(in: name) : nil
        }
        let defaultVersion = Self.resolveNVMAlias("default", base: base, installed: folders.map(\.version), env: env)
        let toolchains = folders.map { folder in
            Toolchain(managerID: "nvm", runtime: "node", ecosystem: .javascript,
                      version: DetectedVersion(version: folder.version, source: "nvm folder name"), path: folder.path,
                      executablePath: env.executable(in: folder.path, "bin/node"), isDefault: folder.version == defaultVersion)
        }
        let defaultBin = toolchains.first(where: \.isDefault).map { join($0.path, "bin") }
        return NVMResult(base: base, toolchains: toolchains, defaultBin: defaultBin)
    }

    /// Resolves an nvm alias ("default", "26", "lts/*", "node") to an installed version, the way `nvm use` would.
    static func resolveNVMAlias(_ alias: String, base: String, installed: [String], env: MachineEnvironment) -> String? {
        var value = alias
        for _ in 0..<6 {
            let file = join(join(base, "alias"), value)
            guard let text = env.text(file)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { break }
            value = text
        }
        let sorted = installed.sorted { VersionText.isOlder($1, than: $0) }
        if value == "node" || value == "stable" { return sorted.first }
        let wanted = value.hasPrefix("v") ? String(value.dropFirst()) : value
        if sorted.contains(wanted) { return wanted }
        let parts = wanted.split(separator: ".").map(String.init)
        guard !parts.isEmpty, parts.allSatisfy({ Int($0) != nil }) else { return nil }
        return sorted.first { $0.split(separator: ".").map(String.init).starts(with: parts) }
    }

    private func fnmToolchains(_ env: MachineEnvironment) -> [Toolchain] {
        let candidates = [env.variable("FNM_DIR"), env.home("Library/Application Support/fnm"), env.home(".local/share/fnm"), env.home(".fnm")]
        guard let base = candidates.compactMap({ $0 }).first(where: { env.isDirectory(join($0, "node-versions")) }) else { return [] }
        let defaultTarget = env.canonical(join(base, "aliases/default"))
        let fnm = env.which("fnm")
        return env.versionFolders(in: join(base, "node-versions")) { $0.hasPrefix("v") ? VersionText.first(in: $0) : nil }.map { folder in
            let install = join(folder.path, "installation")
            return Toolchain(managerID: "fnm", runtime: "node", ecosystem: .javascript,
                             version: DetectedVersion(version: folder.version, source: "fnm folder name"), path: folder.path,
                             executablePath: env.executable(in: install, "bin/node"),
                             isDefault: defaultTarget.map { ScanRoots.isInside($0, folder.path) } ?? false,
                             uninstallCommand: fnm.map { ToolCommand(executable: $0, arguments: ["uninstall", folder.version],
                                                                     effect: "Removes Node \(folder.version) installed by fnm") })
        }
    }

    private func voltaToolchains(_ env: MachineEnvironment) -> [Toolchain] {
        let base = env.location(variables: ["VOLTA_HOME"], default: env.home(".volta")).path
        var defaultVersion: String?
        if let text = env.text(join(base, "tools/user/platform.json")), let data = text.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let node = object["node"] as? [String: Any] {
            defaultVersion = node["runtime"] as? String
        }
        return env.versionFolders(in: join(base, "tools/image/node")).map { folder in
            Toolchain(managerID: "volta", runtime: "node", ecosystem: .javascript,
                      version: DetectedVersion(version: folder.version, source: "Volta folder name"), path: folder.path,
                      executablePath: env.executable(in: folder.path, "bin/node"), isDefault: folder.version == defaultVersion)
        }
    }
}

extension MachineEnvironment {
    /// Toolchains kept as `<base>/<relative>/<version>` (mise, asdf, pyenv, rbenv…).
    func managerFolderToolchains(manager: String, runtime: String, ecosystem: Ecosystem, base: String, relative: String,
                                 binary: String, defaultVersion: String? = nil,
                                 uninstall: ((String, String) -> ToolCommand)? = nil, managerExecutable: String? = nil) -> [Toolchain] {
        let folder = join(base, relative)
        guard isDirectory(folder) else { return [] }
        let exe = managerExecutable.flatMap { which($0) }
        return versionFolders(in: folder).map { entry in
            Toolchain(managerID: manager, runtime: runtime, ecosystem: ecosystem,
                      version: DetectedVersion(version: entry.name == entry.version ? entry.version : entry.version,
                                               source: "\(manager) folder name"),
                      path: entry.path, executablePath: executable(in: entry.path, binary),
                      isDefault: defaultVersion.map { $0 == entry.name || $0 == entry.version } ?? false,
                      uninstallCommand: exe.flatMap { e in uninstall.map { $0(e, entry.name) } })
        }
    }
}
