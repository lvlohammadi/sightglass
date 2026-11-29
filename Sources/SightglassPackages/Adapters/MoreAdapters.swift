import Foundation

/// Gradle and Maven caches, Gradle distributions, and installed JDKs.
public struct JVMAdapter: EcosystemAdapter {
    /// The ecosystem this adapter covers.
    public let ecosystem = Ecosystem.jvm

    /// Creates the adapter.
    public init() {}

    public func inspect(_ env: MachineEnvironment) -> AdapterFindings {
        var f = AdapterFindings()
        // JDKs: read the `release` file; never run /usr/bin/java, which opens an install dialog when no JDK exists.
        for base in [env.system("/Library/Java/JavaVirtualMachines"), env.home("Library/Java/JavaVirtualMachines")] {
            for name in env.children(base) where name.hasSuffix(".jdk") {
                let home = join(base, "\(name)/Contents/Home")
                guard let text = env.text(join(home, "release")),
                      let line = text.split(separator: "\n").first(where: { $0.hasPrefix("JAVA_VERSION=") }),
                      let version = line.split(separator: "\"").dropFirst().first.map(String.init) else { continue }
                f.toolchains.append(Toolchain(managerID: "system", runtime: "java (\(name))", ecosystem: .jvm,
                                              version: DetectedVersion(version: version, source: "JDK release file"),
                                              path: env.canonical(join(base, name)) ?? join(base, name),
                                              executablePath: env.executable(in: home, "bin/java"), isDefault: false))
            }
        }
        let sdkman = env.location(variables: ["SDKMAN_DIR"], default: env.home(".sdkman")).path
        f.toolchains += env.managerFolderToolchains(manager: "sdkman", runtime: "java", ecosystem: .jvm, base: sdkman,
                                                    relative: "candidates/java", binary: "bin/java")

        let gradleHome = env.location(variables: ["GRADLE_USER_HOME"], default: env.home(".gradle"))
        for entry in env.versionFolders(in: join(gradleHome.path, "wrapper/dists"), { name in
            Self.gradleVersion(folderName: name)
        }) {
            f.toolchains.append(Toolchain(managerID: "gradle wrapper", runtime: "gradle", ecosystem: .jvm,
                                          version: DetectedVersion(version: entry.version, source: "Gradle wrapper folder name"),
                                          path: entry.path, executablePath: nil, isDefault: false))
        }
        let gradle = env.which("gradle")
        if let t = env.tool(id: "gradle", name: "Gradle", ecosystem: .jvm, executable: gradle, version: {
            gradle.flatMap { env.homebrewVersion(of: $0) }
        }) { f.tools.append(t) }
        let mvn = env.which("mvn")
        if let t = env.tool(id: "maven", name: "Maven", ecosystem: .jvm, executable: mvn, version: { mvn.flatMap { env.homebrewVersion(of: $0) } }) {
            f.tools.append(t)
        }
        let noGradle = "Gradle has no command that clears its user cache; it removes unused entries itself"
        if let c = env.cache(id: "gradle.caches", tool: "gradle", ecosystem: .jvm, name: "Gradle caches", kind: .downloadCache,
                             at: (join(gradleHome.path, "caches"), gradleHome.source), clean: .none(noGradle)) {
            f.caches.append(c)
        }
        if let c = env.cache(id: "gradle.wrapper", tool: "gradle", ecosystem: .jvm, name: "Gradle distributions", kind: .toolchains,
                             at: (join(gradleHome.path, "wrapper/dists"), gradleHome.source), clean: .none(noGradle)) {
            f.caches.append(c)
        }
        if let c = env.cache(id: "gradle.jdks", tool: "gradle", ecosystem: .jvm, name: "Gradle toolchain JDKs", kind: .toolchains,
                             at: (join(gradleHome.path, "jdks"), gradleHome.source), clean: .none(noGradle)) {
            f.caches.append(c)
        }
        if let c = env.cache(id: "maven.repository", tool: "maven", ecosystem: .jvm, name: "Maven local repository",
                             kind: .downloadCache, at: (env.home(".m2/repository"), "default location"),
                             clean: .none("Maven's purge command resolves dependencies again over the network, so it is not offered")) {
            f.caches.append(c)
        }
        if let c = env.cache(id: "kotlin.native", tool: "kotlin", ecosystem: .jvm, name: "Kotlin/Native toolchains",
                             kind: .toolchains, at: env.location(variables: ["KONAN_DATA_DIR"], default: env.home(".konan")),
                             clean: .none("Kotlin/Native has no clean-up command")) {
            f.caches.append(c)
        }
        return f
    }
}

extension JVMAdapter {
    /// "gradle-8.14.3-bin" → "8.14.3"; "gradle-8.5-all" → "8.5".
    static func gradleVersion(folderName name: String) -> String? {
        guard name.hasPrefix("gradle-") else { return nil }
        var rest = String(name.dropFirst("gradle-".count))
        for suffix in ["-bin", "-all"] where rest.hasSuffix(suffix) { rest = String(rest.dropLast(suffix.count)) }
        return rest.first?.isNumber == true ? rest : nil
    }
}

/// RubyGems, Bundler and rbenv. CocoaPods belongs to the Swift and Apple adapter.
public struct RubyAdapter: EcosystemAdapter {
    /// The ecosystem this adapter covers.
    public let ecosystem = Ecosystem.ruby

    /// Creates the adapter.
    public init() {}

    public func inspect(_ env: MachineEnvironment) -> AdapterFindings {
        var f = AdapterFindings()
        let rbenvRoot = env.location(variables: ["RBENV_ROOT"], default: env.home(".rbenv")).path
        let rbenvDefault = env.text(join(rbenvRoot, "version"))?.split(separator: "\n").first.map(String.init)
        f.toolchains += env.managerFolderToolchains(manager: "rbenv", runtime: "ruby", ecosystem: .ruby, base: rbenvRoot,
            relative: "versions", binary: "bin/ruby", defaultVersion: rbenvDefault, uninstall: { exe, version in
                ToolCommand(executable: exe, arguments: ["uninstall", "-f", version], effect: "Removes Ruby \(version) installed by rbenv")
            }, managerExecutable: "rbenv")
        f.toolchains += env.managerFolderToolchains(manager: "rvm", runtime: "ruby", ecosystem: .ruby, base: env.home(".rvm"),
                                                    relative: "rubies", binary: "bin/ruby")
        f.toolchains += env.managerFolderToolchains(manager: "chruby", runtime: "ruby", ecosystem: .ruby, base: env.home(""),
                                                    relative: ".rubies", binary: "bin/ruby")

        let ruby = env.which("ruby")
        if let t = env.tool(id: "ruby", name: "Ruby", ecosystem: .ruby, executable: ruby, version: {
            env.toolchainVersion(of: ruby, in: f.toolchains) ?? ruby.flatMap { env.homebrewVersion(of: $0) ?? env.safeSystemVersion($0) }
        }) { f.tools.append(t) }
        let gem = env.which("gem")
        if let t = env.tool(id: "gem", name: "RubyGems", ecosystem: .ruby, executable: gem, version: { gem.flatMap { env.safeSystemVersion($0) } }) {
            f.tools.append(t)
        }
        let bundle = env.which("bundle")
        if let t = env.tool(id: "bundler", name: "Bundler", ecosystem: .ruby, executable: bundle, version: {
            bundle.flatMap { env.safeSystemVersion($0) }
        }) { f.tools.append(t) }

        let gemHome = env.location(variables: ["GEM_HOME"], default: env.home(".gem"))
        if let c = env.cache(id: "gem.user", tool: "gem", ecosystem: .ruby, name: "User-installed gems", kind: .globalPackages,
                             at: gemHome, clean: .none("These are installed gems; `gem cleanup` removes old versions but needs a choice per gem")) {
            f.caches.append(c)
        }
        if let c = env.cache(id: "bundler.cache", tool: "bundler", ecosystem: .ruby, name: "Bundler cache", kind: .downloadCache,
                             at: (env.home(".bundle/cache"), "default location"),
                             clean: .none("Bundler cleans its cache only from inside a project (`bundle clean`)")) {
            f.caches.append(c)
        }
        return f
    }
}

/// Composer.
public struct PHPAdapter: EcosystemAdapter {
    /// The ecosystem this adapter covers.
    public let ecosystem = Ecosystem.php

    /// Creates the adapter.
    public init() {}

    public func inspect(_ env: MachineEnvironment) -> AdapterFindings {
        var f = AdapterFindings()
        let composer = env.which("composer")
        if let t = env.tool(id: "composer", name: "Composer", ecosystem: .php, executable: composer, version: {
            composer.flatMap { env.homebrewVersion(of: $0) ?? env.commandVersion($0) }
        }) { f.tools.append(t) }
        let php = env.which("php")
        if let t = env.tool(id: "php", name: "PHP", ecosystem: .php, executable: php, version: {
            php.flatMap { env.homebrewVersion(of: $0) ?? env.commandVersion($0) }
        }) { f.tools.append(t) }
        let clean: CleanSpec = composer.map { .resolved($0, ["clear-cache"], effect: "Deletes Composer's download cache") }
            ?? .none("composer is not installed, so its own clean-up command cannot run")
        for location in [env.location(variables: ["COMPOSER_CACHE_DIR"], default: env.home("Library/Caches/composer")),
                         (env.home(".composer/cache"), "default location"), (env.home(".cache/composer"), "default location")] {
            if let c = env.cache(id: "composer.cache", tool: "composer", ecosystem: .php, name: "Composer cache",
                                 kind: .downloadCache, at: location, clean: clean) {
                f.caches.append(c)
                break
            }
        }
        let composerHome = env.location(variables: ["COMPOSER_HOME"], default: env.home(".composer"))
        if let c = env.cache(id: "composer.global", tool: "composer", ecosystem: .php, name: "Composer global packages",
                             kind: .globalPackages, at: (join(composerHome.path, "vendor"), composerHome.source),
                             clean: .none("These are globally installed packages; remove one with `composer global remove <name>`")) {
            f.caches.append(c)
        }
        return f
    }
}

/// NuGet and .NET SDKs.
public struct DotNetAdapter: EcosystemAdapter {
    /// The ecosystem this adapter covers.
    public let ecosystem = Ecosystem.dotnet

    /// Creates the adapter.
    public init() {}

    public func inspect(_ env: MachineEnvironment) -> AdapterFindings {
        var f = AdapterFindings()
        for base in [env.home(".dotnet"), env.system("/usr/local/share/dotnet")] {
            for entry in env.versionFolders(in: join(base, "sdk")) {
                f.toolchains.append(Toolchain(managerID: base.hasPrefix(env.home) ? "dotnet-install" : "system", runtime: "dotnet sdk",
                                              ecosystem: .dotnet, version: DetectedVersion(version: entry.version, source: ".NET SDK folder name"),
                                              path: entry.path, executablePath: nil, isDefault: false))
            }
        }
        let dotnet = env.which("dotnet")
        if let t = env.tool(id: "dotnet", name: ".NET CLI", ecosystem: .dotnet, executable: dotnet, version: {
            dotnet.flatMap { env.commandVersion($0) }
        }) { f.tools.append(t) }
        let packages = env.location(variables: ["NUGET_PACKAGES"], default: env.home(".nuget/packages"))
        if let c = env.cache(id: "nuget.packages", tool: "dotnet", ecosystem: .dotnet, name: "NuGet packages", kind: .downloadCache,
                             at: packages, clean: dotnet.map {
                                 .resolved($0, ["nuget", "locals", "all", "--clear"], effect: "Deletes every NuGet local cache (packages, HTTP cache, temp)")
                             } ?? .none("dotnet is not installed")) {
            f.caches.append(c)
        }
        return f
    }
}

/// SwiftPM and CocoaPods caches; DerivedData and simulators when Xcode or their folders exist.
public struct AppleAdapter: EcosystemAdapter {
    /// The ecosystem this adapter covers.
    public let ecosystem = Ecosystem.apple

    /// Creates the adapter.
    public init() {}

    public func inspect(_ env: MachineEnvironment) -> AdapterFindings {
        var f = AdapterFindings()
        // An Xcode bundle counts only when it holds a working xcodebuild (an interrupted install leaves a shell).
        var hasXcode = false
        for name in env.children(env.system("/Applications")) where name.hasPrefix("Xcode") && name.hasSuffix(".app") {
            let bundle = join(env.system("/Applications"), name)
            guard env.isExecutable(join(bundle, "Contents/Developer/usr/bin/xcodebuild")),
                  let version = NSDictionary(contentsOfFile: join(bundle, "Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
            else { continue }
            hasXcode = true
            f.toolchains.append(Toolchain(managerID: "xcode", runtime: "xcode (\(name))", ecosystem: .apple,
                                          version: DetectedVersion(version: version, source: "Info.plist of \(name)"),
                                          path: env.canonical(bundle) ?? bundle,
                                          executablePath: join(bundle, "Contents/Developer/usr/bin/xcodebuild"), isDefault: false))
        }
        let swift = env.hasDeveloperTools ? env.which("swift") : nil
        if let t = env.tool(id: "swift", name: "Swift", ecosystem: .apple, executable: swift, version: {
            swift.flatMap { env.commandVersion($0, ["--version"], timeout: 10, after: "Swift version") }
        }) { f.tools.append(t) }
        let pod = env.which("pod")
        if let t = env.tool(id: "cocoapods", name: "CocoaPods", ecosystem: .apple, executable: pod, version: {
            pod.flatMap { env.homebrewVersion(of: $0) ?? env.commandVersion($0) }
        }) { f.tools.append(t) }

        let toolchainsFolder = env.home("Library/Developer/Toolchains")
        for name in env.children(toolchainsFolder) where name.hasSuffix(".xctoolchain") {
            let path = join(toolchainsFolder, name)
            if let version = VersionText.first(in: name) {
                f.toolchains.append(Toolchain(managerID: "swift.org", runtime: "swift", ecosystem: .apple,
                                              version: DetectedVersion(version: version, source: "toolchain folder name"),
                                              path: env.canonical(path) ?? path, executablePath: env.executable(in: path, "usr/bin/swift"),
                                              isDefault: false))
            }
        }

        if let c = env.cache(id: "swiftpm.cache", tool: "swift", ecosystem: .apple, name: "SwiftPM repository cache", kind: .downloadCache,
                             at: (env.home("Library/Caches/org.swift.swiftpm"), "default location"),
                             clean: swift.map { .resolved($0, ["package", "purge-cache"], effect: "Deletes SwiftPM's global repository and manifest cache") }
                                ?? .none("Swift is not installed")) {
            f.caches.append(c)
        }
        if let c = env.cache(id: "swiftpm.user", tool: "swift", ecosystem: .apple, name: "SwiftPM user cache", kind: .downloadCache,
                             at: (env.home(".swiftpm/cache"), "default location"),
                             clean: swift.map { .resolved($0, ["package", "purge-cache"], effect: "Deletes SwiftPM's global repository and manifest cache") }
                                ?? .none("Swift is not installed")) {
            f.caches.append(c)
        }
        if let c = env.cache(id: "cocoapods.cache", tool: "cocoapods", ecosystem: .apple, name: "CocoaPods download cache",
                             kind: .downloadCache, at: (env.home("Library/Caches/CocoaPods"), "default location"),
                             clean: pod.map { .resolved($0, ["cache", "clean", "--all"], effect: "Deletes every pod in CocoaPods' download cache") }
                                ?? .none("pod is not installed")) {
            f.caches.append(c)
        }
        if let c = env.cache(id: "cocoapods.repos", tool: "cocoapods", ecosystem: .apple, name: "CocoaPods spec repositories",
                             kind: .downloadCache, at: {
                                 let home = env.location(variables: ["CP_HOME_DIR"], default: env.home(".cocoapods"))
                                 return (join(home.path, "repos"), home.source)
                             }(),
                             clean: .none("Spec repositories are git checkouts CocoaPods needs to resolve pods; remove one with `pod repo remove <name>`")) {
            f.caches.append(c)
        }
        let noXcodeTool = "Xcode has no command-line tool that clears this; delete it from Xcode's settings or the Finder"
        let derivedData = env.location(variables: ["DERIVED_DATA_DIR"], default: env.home("Library/Developer/Xcode/DerivedData"))
        if let c = env.cache(id: "xcode.deriveddata", tool: "xcode", ecosystem: .apple, name: "Xcode DerivedData", kind: .buildCache,
                             at: derivedData, clean: .none(noXcodeTool)) {
            f.caches.append(c)
        }
        // Inside DerivedData; listed for its own size, counted once in totals (see PackagesScanner.summarize).
        if let c = env.cache(id: "xcode.modulecache", tool: "xcode", ecosystem: .apple, name: "Xcode module cache", kind: .buildCache,
                             at: (join(derivedData.path, "ModuleCache.noindex"), derivedData.source),
                             clean: .none("Xcode rebuilds its module cache on the next build; there is no command to clear it")) {
            f.caches.append(c)
        }
        if let userCache = env.userCacheDirectory {
            if let c = env.cache(id: "clang.modulecache", tool: "swift", ecosystem: .apple, name: "Clang module cache (command line)",
                                 kind: .buildCache, at: (join(userCache, "clang/ModuleCache"), "DARWIN_USER_CACHE_DIR"),
                                 clean: .none("Clang rebuilds its module cache on the next build; there is no command to clear it")) {
                f.caches.append(c)
            }
            if let c = env.cache(id: "xcode.usercache", tool: "xcode", ecosystem: .apple, name: "Xcode cache (per-user temporary)",
                                 kind: .buildCache, at: (join(userCache, "com.apple.dt.Xcode"), "DARWIN_USER_CACHE_DIR"),
                                 clean: .none(noXcodeTool)) {
                f.caches.append(c)
            }
        }
        if let c = env.cache(id: "xcode.caches", tool: "xcode", ecosystem: .apple, name: "Xcode caches", kind: .buildCache,
                             at: (env.home("Library/Caches/com.apple.dt.Xcode"), "default location"), clean: .none(noXcodeTool)) {
            f.caches.append(c)
        }
        for platform in ["iOS", "watchOS", "tvOS", "visionOS", "macOS"] {
            if let c = env.cache(id: "xcode.devicesupport.\(platform.lowercased())", tool: "xcode", ecosystem: .apple,
                                 name: "\(platform) device support files", kind: .buildCache,
                                 at: (env.home("Library/Developer/Xcode/\(platform) DeviceSupport"), "default location"),
                                 clean: .none(noXcodeTool + "; Xcode copies them again when that device connects")) {
                f.caches.append(c)
            }
        }
        if let c = env.cache(id: "xcode.archives", tool: "xcode", ecosystem: .apple, name: "Xcode archives", kind: .buildCache,
                             at: (env.home("Library/Developer/Xcode/Archives"), "default location"),
                             clean: .none("Archives are builds you may need for crash symbolication or resubmission; delete single ones in Xcode's Organizer")) {
            f.caches.append(c)
        }
        if let c = env.cache(id: "xcode.downloads", tool: "xcode", ecosystem: .apple, name: "Xcode component downloads", kind: .downloadCache,
                             at: (env.home("Library/Developer/DVTDownloads"), "default location"), clean: .none(noXcodeTool)) {
            f.caches.append(c)
        }
        if let c = env.cache(id: "simulator.testdevices", tool: "xcode", ecosystem: .apple, name: "Simulator clones for tests",
                             kind: .simulators, at: (env.home("Library/Developer/XCTestDevices"), "default location"),
                             clean: .none("Xcode creates and removes test clones itself; Sightglass offers no command for them")) {
            f.caches.append(c)
        }
        if let c = env.cache(id: "simulator.caches", tool: "xcode", ecosystem: .apple, name: "Simulator caches", kind: .simulators,
                             at: (env.home("Library/Developer/CoreSimulator/Caches"), "default location"),
                             clean: .none("The simulator rebuilds these caches; there is no command to clear them")) {
            f.caches.append(c)
        }
        // Runtime disk images. The mounted runtimes under /Library/Developer/CoreSimulator/Volumes are other
        // volumes and are not walked; their images here are what takes the space.
        if let c = env.cache(id: "simulator.runtimes", tool: "xcode", ecosystem: .apple, name: "Simulator runtime images", kind: .simulators,
                             at: (env.system("/Library/Developer/CoreSimulator/Images"), "default location"),
                             clean: .none("Delete a runtime in Xcode's Components settings or with `xcrun simctl runtime delete <identifier>`")) {
            f.caches.append(c)
        }
        let xcrun = hasXcode ? env.which("xcrun") : nil
        if let c = env.cache(id: "simulator.devices", tool: "xcode", ecosystem: .apple, name: "Simulator devices", kind: .simulators,
                             at: (env.home("Library/Developer/CoreSimulator/Devices"), "default location"),
                             clean: xcrun.map { .resolved($0, ["simctl", "delete", "unavailable"],
                                effect: "Deletes simulator devices whose runtime is no longer installed") }
                                ?? .none("Xcode is not installed, so `simctl` cannot run")) {
            var devices = c
            devices.itemCount = Self.simulatorDeviceCount(in: c.path, env: env)
            f.caches.append(devices)
        }
        return f
    }
}

extension AppleAdapter {
    /// Simulator devices: folders under CoreSimulator/Devices that hold a `device.plist`, which is what `simctl list devices` lists.
    static func simulatorDeviceCount(in folder: String, env: MachineEnvironment) -> Int {
        env.children(folder).filter { env.exists(join(folder, "\($0)/device.plist")) }.count
    }
}

/// Homebrew's download cache, installed formulae and casks, and runtimes installed through it.
public struct HomebrewAdapter: EcosystemAdapter {
    /// The ecosystem this adapter covers.
    public let ecosystem = Ecosystem.homebrew

    /// Creates the adapter.
    public init() {}

    /// Formula names whose Cellar folders are language runtimes, with the runtime they provide.
    static let runtimeFormulae: [(prefix: String, runtime: String, ecosystem: Ecosystem)] = [
        ("node", "node", .javascript), ("python@", "python", .python), ("go", "go", .go), ("rust", "rust", .rust),
        ("openjdk", "java", .jvm), ("ruby", "ruby", .ruby), ("php", "php", .php), ("deno", "deno", .javascript),
        ("bun", "bun", .javascript), ("dotnet", "dotnet", .dotnet), ("kotlin", "kotlin", .jvm), ("gradle", "gradle", .jvm),
    ]

    /// The runtime a Cellar formula provides: "node" and "node@22" match "node"; "python@3.13" matches "python@".
    static func runtimeFormula(_ formula: String) -> (prefix: String, runtime: String, ecosystem: Ecosystem)? {
        runtimeFormulae.first { entry in
            entry.prefix.hasSuffix("@") ? formula.hasPrefix(entry.prefix)
                : formula == entry.prefix || formula.hasPrefix(entry.prefix + "@")
        }
    }

    public func inspect(_ env: MachineEnvironment) -> AdapterFindings {
        var f = AdapterFindings()
        let prefix = env.variable("HOMEBREW_PREFIX") ?? [env.system("/opt/homebrew"), env.system("/usr/local")]
            .first { env.isExecutable(join($0, "bin/brew")) } ?? ""
        guard !prefix.isEmpty, env.isExecutable(join(prefix, "bin/brew")) else { return f }
        let brew = join(prefix, "bin/brew")
        if let t = env.tool(id: "brew", name: "Homebrew", ecosystem: .homebrew, executable: brew, version: {
            env.commandVersion(brew, ["--version"], timeout: 15)
        }) { f.tools.append(t) }

        let cellar = env.variable("HOMEBREW_CELLAR") ?? join(prefix, "Cellar")
        for formula in env.children(cellar) {
            guard let match = Self.runtimeFormula(formula) else { continue }
            for entry in env.versionFolders(in: join(cellar, formula), { $0 }) {
                let version = entry.name.split(separator: "_").first.map(String.init) ?? entry.name
                f.toolchains.append(Toolchain(managerID: "homebrew", runtime: "\(match.runtime) (\(formula))", ecosystem: match.ecosystem,
                                              version: DetectedVersion(version: version, source: "Homebrew Cellar folder name"),
                                              path: entry.path, executablePath: nil, isDefault: false))
            }
        }

        let cache = env.location(variables: ["HOMEBREW_CACHE"], default: env.home("Library/Caches/Homebrew"))
        if let c = env.cache(id: "homebrew.cache", tool: "brew", ecosystem: .homebrew, name: "Homebrew download cache",
                             kind: .downloadCache, at: cache,
                             clean: .resolved(brew, ["cleanup", "--prune=all"],
                                effect: "Deletes every cached download and removes old versions of installed formulae and casks")) {
            f.caches.append(c)
        }
        if let c = env.cache(id: "homebrew.cellar", tool: "brew", ecosystem: .homebrew, name: "Installed formulae", kind: .globalPackages,
                             at: (cellar, "HOMEBREW_CELLAR or prefix"),
                             clean: .none("These are installed formulae; remove one with `brew uninstall <name>`")) {
            f.caches.append(c)
        }
        if let c = env.cache(id: "homebrew.caskroom", tool: "brew", ecosystem: .homebrew, name: "Installed casks", kind: .globalPackages,
                             at: (join(prefix, "Caskroom"), "prefix"),
                             clean: .none("These are installed casks; remove one with `brew uninstall --cask <name>`")) {
            f.caches.append(c)
        }
        return f
    }
}

/// Browsers downloaded by Playwright and Puppeteer.
public struct TestBrowsersAdapter: EcosystemAdapter {
    /// The ecosystem this adapter covers.
    public let ecosystem = Ecosystem.testBrowsers

    /// Creates the adapter.
    public init() {}

    public func inspect(_ env: MachineEnvironment) -> AdapterFindings {
        var f = AdapterFindings()
        let playwright = env.location(variables: ["PLAYWRIGHT_BROWSERS_PATH"], default: env.home("Library/Caches/ms-playwright"))
        if let c = env.cache(id: "playwright.browsers", tool: "playwright", ecosystem: .testBrowsers, name: "Playwright browsers",
                             kind: .browsers, at: playwright,
                             clean: .none("`playwright uninstall` runs through npx, which may download; remove a browser build from its own project instead")) {
            f.caches.append(c)
            // Folder names are "<browser>-<build>": chromium-1248, firefox-1555, webkit-2370.
            for name in env.children(c.path) where !name.hasPrefix(".") {
                guard let dash = name.lastIndex(of: "-"), let build = Int(name[name.index(after: dash)...]) else { continue }
                let path = join(c.path, name)
                guard env.isDirectory(path) else { continue }
                f.toolchains.append(Toolchain(managerID: "playwright", runtime: String(name[..<dash]), ecosystem: .testBrowsers,
                                              version: DetectedVersion(version: String(build), source: "Playwright build number in folder name"),
                                              path: env.canonical(path) ?? path, executablePath: nil, isDefault: false))
            }
        }
        let puppeteer = env.location(variables: ["PUPPETEER_CACHE_DIR"], default: env.home(".cache/puppeteer"))
        if let c = env.cache(id: "puppeteer.browsers", tool: "puppeteer", ecosystem: .testBrowsers, name: "Puppeteer browsers",
                             kind: .browsers, at: puppeteer,
                             clean: .none("`@puppeteer/browsers clear` runs through npx, which may download")) {
            f.caches.append(c)
            // Layout: <browser>/<platform>-<version>.
            for browser in env.children(c.path) where env.isDirectory(join(c.path, browser)) {
                for build in env.children(join(c.path, browser)) {
                    guard let dash = build.firstIndex(of: "-") else { continue }
                    let version = String(build[build.index(after: dash)...])
                    let path = join(c.path, "\(browser)/\(build)")
                    f.toolchains.append(Toolchain(managerID: "puppeteer", runtime: browser, ecosystem: .testBrowsers,
                                                  version: DetectedVersion(version: version, source: "Puppeteer folder name"),
                                                  path: env.canonical(path) ?? path, executablePath: nil, isDefault: false))
                }
            }
        }
        return f
    }
}
