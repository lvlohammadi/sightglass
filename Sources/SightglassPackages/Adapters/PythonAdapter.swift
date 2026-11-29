import Foundation

/// pip, pipx, uv, Poetry, Conda and pyenv, and Python installs from python.org, Homebrew, pyenv and uv.
/// Project virtual environments are found by the dependency-folder scan.
public struct PythonAdapter: EcosystemAdapter {
    /// The ecosystem this adapter covers.
    public let ecosystem = Ecosystem.python

    /// Creates the adapter.
    public init() {}

    public func inspect(_ env: MachineEnvironment) -> AdapterFindings {
        var f = AdapterFindings()

        // Toolchains: python.org frameworks, pyenv, uv-managed Pythons.
        let framework = env.system("/Library/Frameworks/Python.framework/Versions")
        for entry in env.versionFolders(in: framework) {
            let plist = join(entry.path, "Resources/Info.plist")
            let full = (NSDictionary(contentsOfFile: plist)?["CFBundleShortVersionString"] as? String).flatMap { VersionText.first(in: $0) }
            let version = full.map { DetectedVersion(version: $0, source: "Info.plist of Python.framework \(entry.name)") }
                ?? DetectedVersion(version: entry.version, source: "Python.framework folder name (major.minor only)")
            f.toolchains.append(Toolchain(managerID: "python.org", runtime: "python", ecosystem: .python, version: version,
                                          path: entry.path, executablePath: env.executable(in: entry.path, "bin/python3"),
                                          isDefault: false))
        }
        let pyenvRoot = env.location(variables: ["PYENV_ROOT"], default: env.home(".pyenv")).path
        let pyenvDefault = env.text(join(pyenvRoot, "version"))?.split(separator: "\n").first.map(String.init)
        f.toolchains += env.managerFolderToolchains(manager: "pyenv", runtime: "python", ecosystem: .python, base: pyenvRoot,
            relative: "versions", binary: "bin/python", defaultVersion: pyenvDefault, uninstall: { exe, version in
                ToolCommand(executable: exe, arguments: ["uninstall", "-f", version], effect: "Removes Python \(version) installed by pyenv")
            }, managerExecutable: "pyenv")
        let uvData = env.location(variables: ["UV_PYTHON_INSTALL_DIR"], default: env.home(".local/share/uv/python")).path
        for entry in env.versionFolders(in: uvData) where entry.name.hasPrefix("cpython-") || entry.name.hasPrefix("pypy-") {
            f.toolchains.append(Toolchain(managerID: "uv", runtime: "python", ecosystem: .python,
                                          version: DetectedVersion(version: entry.version, source: "uv folder name"), path: entry.path,
                                          executablePath: env.executable(in: entry.path, "bin/python3"), isDefault: false))
        }

        let python = env.which("python3")
        if let t = env.tool(id: "python", name: "Python", ecosystem: .python, executable: python, version: {
            env.toolchainVersion(of: python, in: f.toolchains) ?? python.flatMap { env.safeSystemVersion($0) }
        }) { f.tools.append(t) }
        let pip = env.which("pip3") ?? env.which("pip")
        if let t = env.tool(id: "pip", name: "pip", ecosystem: .python, executable: pip, version: {
            pip.flatMap { env.safeSystemVersion($0) }
        }) { f.tools.append(t) }
        let pipx = env.which("pipx")
        if let t = env.tool(id: "pipx", name: "pipx", ecosystem: .python, executable: pipx, version: {
            pipx.flatMap { env.homebrewVersion(of: $0) ?? env.commandVersion($0) }
        }) { f.tools.append(t) }
        let uv = env.which("uv")
        if let t = env.tool(id: "uv", name: "uv", ecosystem: .python, executable: uv, version: { uv.flatMap { env.commandVersion($0) } }) {
            f.tools.append(t)
        }
        let poetry = env.which("poetry")
        if let t = env.tool(id: "poetry", name: "Poetry", ecosystem: .python, executable: poetry, version: {
            poetry.flatMap { env.commandVersion($0) }
        }) { f.tools.append(t) }
        let pyenv = env.which("pyenv")
        if let t = env.tool(id: "pyenv", name: "pyenv", ecosystem: .python, executable: pyenv, version: {
            pyenv.flatMap { env.commandVersion($0) }
        }) { f.tools.append(t) }

        // Caches.
        let pipCache = env.location(variables: ["PIP_CACHE_DIR"], default: env.home("Library/Caches/pip"))
        if let c = env.cache(id: "pip.cache", tool: "pip", ecosystem: .python, name: "pip cache", kind: .downloadCache, at: pipCache,
                             clean: pip.map { .resolved($0, ["cache", "purge"], effect: "Deletes pip's download and wheel cache") }
                                ?? .none("pip is not installed")) {
            f.caches.append(c)
        }
        let pipxHome = env.location(variables: ["PIPX_HOME"], default: env.home(".local/pipx"))
        if let c = env.cache(id: "pipx.venvs", tool: "pipx", ecosystem: .python, name: "pipx applications", kind: .globalPackages,
                             at: (join(pipxHome.path, "venvs"), pipxHome.source),
                             clean: .none("These are installed applications, not a cache; remove one with `pipx uninstall <name>`")) {
            f.caches.append(c)
        }
        let uvCache = env.location(variables: ["UV_CACHE_DIR"], default: env.home(".cache/uv"))
        if let c = env.cache(id: "uv.cache", tool: "uv", ecosystem: .python, name: "uv cache", kind: .downloadCache, at: uvCache,
                             clean: uv.map { .resolved($0, ["cache", "clean"], effect: "Deletes uv's whole cache") } ?? .none("uv is not installed")) {
            f.caches.append(c)
        }
        let poetryCache = env.location(variables: ["POETRY_CACHE_DIR"], default: env.home("Library/Caches/pypoetry"))
        if let c = env.cache(id: "poetry.cache", tool: "poetry", ecosystem: .python, name: "Poetry cache", kind: .downloadCache,
                             at: poetryCache, clean: poetry.map {
                                 .resolved($0, ["cache", "clear", "PyPI", "--all", "--no-interaction"], effect: "Deletes Poetry's PyPI cache")
                             } ?? .none("poetry is not installed")) {
            f.caches.append(c)
        }
        // Conda: the package cache sits inside each installation.
        for name in ["miniconda3", "anaconda3", "miniforge3", "mambaforge", "opt/miniconda3", "opt/anaconda3"] {
            let root = env.home(name)
            guard env.isDirectory(join(root, "pkgs")) else { continue }
            let conda = join(root, "bin/conda")
            if let c = env.cache(id: "conda.pkgs.\(name)", tool: "conda", ecosystem: .python, name: "Conda package cache (\(name))",
                                 kind: .downloadCache, at: (join(root, "pkgs"), "default location"),
                                 clean: env.isExecutable(conda)
                                    ? .resolved(conda, ["clean", "--all", "--yes"], effect: "Deletes Conda's unused packages, tarballs and index cache")
                                    : .none("conda is missing from this installation")) {
                f.caches.append(c)
            }
            if env.isExecutable(conda), !f.tools.contains(where: { $0.id == "conda" }),
               let t = env.tool(id: "conda", name: "Conda", ecosystem: .python, executable: conda, version: { env.commandVersion(conda) }) {
                f.tools.append(t)
            }
        }
        return f
    }
}

extension MachineEnvironment {
    /// Runs `--version` unless the executable is one of macOS's `/usr/bin` stubs whose tools are missing,
    /// which would open an install dialog instead of answering.
    func safeSystemVersion(_ executable: String) -> DetectedVersion? {
        if executable.hasPrefix(system("/usr/bin/")), !hasDeveloperTools { return nil }
        return commandVersion(executable)
    }

    /// True when the Command Line Tools or Xcode are installed, so `/usr/bin` developer stubs answer.
    var hasDeveloperTools: Bool {
        isDirectory(system("/Library/Developer/CommandLineTools/usr/bin")) || isDirectory(system("/Applications/Xcode.app"))
    }

    /// The version of a Homebrew formula from the Cellar folder its executable links into.
    func homebrewVersion(of executable: String) -> DetectedVersion? {
        guard let real = canonical(executable), let range = real.range(of: "/Cellar/") else { return nil }
        let parts = real[range.upperBound...].split(separator: "/")
        guard parts.count >= 2 else { return nil }
        let formula = String(parts[0])
        let folder = String(parts[1])
        // Cellar folders carry a revision suffix ("1.2.3_1") that is not part of the version.
        let version = folder.split(separator: "_").first.map(String.init) ?? folder
        return DetectedVersion(version: version, source: "Homebrew Cellar folder \(formula)/\(folder)")
    }
}
