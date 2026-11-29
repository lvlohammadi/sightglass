import Foundation

/// Cargo's registry and git caches and rustup toolchains. `target` folders are found by the dependency-folder scan.
public struct RustAdapter: EcosystemAdapter {
    /// The ecosystem this adapter covers.
    public let ecosystem = Ecosystem.rust

    /// Creates the adapter.
    public init() {}

    public func inspect(_ env: MachineEnvironment) -> AdapterFindings {
        var f = AdapterFindings()
        let cargoHome = env.location(variables: ["CARGO_HOME"], default: env.home(".cargo"))
        let rustupHome = env.location(variables: ["RUSTUP_HOME"], default: env.home(".rustup"))
        let rustup = env.which("rustup", extraFolders: [join(cargoHome.path, "bin")])
        let cargo = env.which("cargo", extraFolders: [join(cargoHome.path, "bin")])

        let settings = env.text(join(rustupHome.path, "settings.toml")) ?? ""
        let defaultToolchain = settings.split(separator: "\n").first { $0.hasPrefix("default_toolchain") }
            .flatMap { $0.split(separator: "\"").dropFirst().first.map(String.init) }
        for entry in env.versionFolders(in: join(rustupHome.path, "toolchains"), { $0 }) {
            let version = Self.rustcVersion(toolchain: entry.path, env: env)
                ?? DetectedVersion(version: entry.name, source: "rustup toolchain name")
            f.toolchains.append(Toolchain(
                managerID: "rustup", runtime: "rust (\(entry.name))", ecosystem: .rust, version: version, path: entry.path,
                executablePath: env.executable(in: entry.path, "bin/rustc"), isDefault: entry.name == defaultToolchain,
                uninstallCommand: rustup.map { ToolCommand(executable: $0, arguments: ["toolchain", "uninstall", entry.name],
                                                           effect: "Removes the \(entry.name) toolchain") }))
        }
        if let t = env.tool(id: "rustup", name: "rustup", ecosystem: .rust, executable: rustup, version: {
            rustup.flatMap { env.commandVersion($0) }
        }) { f.tools.append(t) }
        if let t = env.tool(id: "cargo", name: "Cargo", ecosystem: .rust, executable: cargo, version: {
            // Through rustup, `cargo` is a proxy for the default toolchain. Cargo is released with Rust and
            // reports the toolchain's version (the manifest's own cargo entry is the crate version, 0.x).
            if let c = f.toolchains.first(where: \.isDefault), let v = Self.rustcVersion(toolchain: c.path, env: env) {
                return DetectedVersion(version: v.version, source: "rustup channel manifest of the default toolchain")
            }
            return cargo.flatMap { env.commandVersion($0) }
        }) { f.tools.append(t) }

        let noCargoCommand = "Cargo has no stable command that clears its download caches"
        if let c = env.cache(id: "cargo.registry", tool: "cargo", ecosystem: .rust, name: "Cargo registry", kind: .downloadCache,
                             at: (join(cargoHome.path, "registry"), cargoHome.source), clean: .none(noCargoCommand)) {
            f.caches.append(c)
        }
        if let c = env.cache(id: "cargo.git", tool: "cargo", ecosystem: .rust, name: "Cargo git checkouts", kind: .downloadCache,
                             at: (join(cargoHome.path, "git"), cargoHome.source), clean: .none(noCargoCommand)) {
            f.caches.append(c)
        }
        if let c = env.cache(id: "rustup.toolchains", tool: "rustup", ecosystem: .rust, name: "rustup toolchains", kind: .toolchains,
                             at: (join(rustupHome.path, "toolchains"), rustupHome.source),
                             clean: .none("Remove single toolchains with their own uninstall command")) {
            f.caches.append(c)
        }
        if let c = env.cache(id: "rustup.downloads", tool: "rustup", ecosystem: .rust, name: "rustup downloads", kind: .downloadCache,
                             at: (join(rustupHome.path, "downloads"), rustupHome.source),
                             clean: .none("rustup clears its downloads folder itself after an install")) {
            f.caches.append(c)
        }
        return f
    }

    /// The rustc version recorded in a toolchain's channel manifest.
    static func rustcVersion(toolchain: String, env: MachineEnvironment) -> DetectedVersion? {
        packageVersion("rustc", toolchain: toolchain, env: env)
    }

    /// The version of `package` in `lib/rustlib/multirust-channel-manifest.toml`.
    static func packageVersion(_ package: String, toolchain: String, env: MachineEnvironment) -> DetectedVersion? {
        let manifest = join(toolchain, "lib/rustlib/multirust-channel-manifest.toml")
        guard let text = env.text(manifest) else { return nil }
        var inSection = false
        for line in text.split(separator: "\n") {
            if line.hasPrefix("[") { inSection = line == "[pkg.\(package)]" ; continue }
            if inSection, line.hasPrefix("version = "), let version = VersionText.first(in: String(line)) {
                return DetectedVersion(version: version, source: "rustup channel manifest")
            }
        }
        return nil
    }
}

/// The Go module and build caches, the Go install and toolchains Go downloaded itself.
public struct GoAdapter: EcosystemAdapter {
    /// The ecosystem this adapter covers.
    public let ecosystem = Ecosystem.go

    /// Creates the adapter.
    public init() {}

    public func inspect(_ env: MachineEnvironment) -> AdapterFindings {
        var f = AdapterFindings()
        let goroot = env.variable("GOROOT").map { env.expandTilde($0) } ?? env.system("/usr/local/go")
        let go = env.which("go", extraFolders: [join(goroot, "bin")])
        var gorootVersion: DetectedVersion?
        // GOROOT/VERSION's first line is "go1.25.6".
        if let first = env.text(join(goroot, "VERSION"))?.split(separator: "\n").first, let v = VersionText.first(in: String(first)) {
            gorootVersion = DetectedVersion(version: v, source: "\(goroot)/VERSION")
            f.toolchains.append(Toolchain(managerID: "go.dev", runtime: "go", ecosystem: .go, version: DetectedVersion(version: v, source: "GOROOT/VERSION"),
                                          path: env.canonical(goroot) ?? goroot, executablePath: env.executable(in: goroot, "bin/go"), isDefault: true))
        }
        if let t = env.tool(id: "go", name: "Go", ecosystem: .go, executable: go, version: {
            if let go, let real = env.canonical(go), ScanRoots.isInside(real, env.canonical(goroot) ?? goroot) { return gorootVersion }
            return go.flatMap { env.commandVersion($0, ["version"]) }
        }) { f.tools.append(t) }

        let gopath = env.location(variables: ["GOPATH"], default: env.home("go"))
        let modcache = env.variable("GOMODCACHE").map { (env.expandTilde($0), "GOMODCACHE") } ?? (join(gopath.path, "pkg/mod"), gopath.source)
        // Toolchains Go downloads for GOTOOLCHAIN live inside the module cache.
        let toolchainFolder = join(modcache.0, "golang.org")
        for name in env.children(toolchainFolder) where name.hasPrefix("toolchain@") {
            let path = join(toolchainFolder, name)
            guard let v = name.range(of: "-go").map({ String(name[$0.upperBound...]) }).flatMap({ VersionText.first(in: $0) }) else { continue }
            f.toolchains.append(Toolchain(managerID: "go toolchain", runtime: "go", ecosystem: .go,
                                          version: DetectedVersion(version: v, source: "module cache folder name"),
                                          path: env.canonical(path) ?? path, executablePath: env.executable(in: path, "bin/go"), isDefault: false))
        }
        if let c = env.cache(id: "go.modcache", tool: "go", ecosystem: .go, name: "Go module cache", kind: .downloadCache, at: modcache,
                             clean: go.map { .resolved($0, ["clean", "-modcache"], effect: "Deletes every downloaded module (and downloaded Go toolchains)") }
                                ?? .none("go is not installed")) {
            f.caches.append(c)
        }
        let gocache = env.location(variables: ["GOCACHE"], default: env.home("Library/Caches/go-build"))
        if let c = env.cache(id: "go.buildcache", tool: "go", ecosystem: .go, name: "Go build cache", kind: .buildCache, at: gocache,
                             clean: go.map { .resolved($0, ["clean", "-cache"], effect: "Deletes Go's build cache; the next build is slower") }
                                ?? .none("go is not installed")) {
            f.caches.append(c)
        }
        return f
    }
}
