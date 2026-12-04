import Foundation
import SightglassEngine
import Synchronization
import Testing
@testable import SightglassPackages

@Suite("Dependency folders and their lockfiles")
struct DependencyFinderTests {
    func find(_ f: Fixture, excluded: Set<String> = []) -> [String: DependencyFolder] {
        let result = DependencyFinder(excludedPaths: excluded).find(in: [f.path("work")])
        #expect(result.complete)
        return Dictionary(result.folders.map { (String($0.path.dropFirst(f.root.count + 1)), $0) }, uniquingKeysWith: { a, _ in a })
    }

    @Test("Each lockfile ties node_modules to its package manager")
    func nodeLockfiles() {
        let f = Fixture()
        let cases = [("pnpm-lock.yaml", "pnpm"), ("package-lock.json", "npm"), ("yarn.lock", "yarn"), ("bun.lock", "bun"),
                     ("bun.lockb", "bun"), ("npm-shrinkwrap.json", "npm"), ("deno.lock", "deno")]
        for (lock, _) in cases {
            f.file("work/\(lock)-app/package.json", text: "{}")
            f.file("work/\(lock)-app/\(lock)", text: "")
            f.dir("work/\(lock)-app/node_modules/left-pad")
        }
        let found = find(f)
        for (lock, tool) in cases {
            let folder = found["work/\(lock)-app/node_modules"]
            #expect(folder?.kind == .nodeModules)
            #expect(folder?.rebuildSource?.toolID == tool, "\(lock)")
            #expect(folder?.rebuildSource?.lockfile == f.path("work/\(lock)-app/\(lock)"))
            #expect(folder?.rebuildSource?.manifest == f.path("work/\(lock)-app/package.json"))
        }
    }

    @Test("Nested node_modules are not counted twice; a workspace package uses the top lockfile")
    func workspaces() {
        let f = Fixture()
        f.file("work/mono/pnpm-lock.yaml", text: "")
        f.file("work/mono/package.json", text: "{}")
        f.dir("work/mono/node_modules/.pnpm/react@19/node_modules/react")
        f.file("work/mono/packages/ui/package.json", text: "{}")
        f.dir("work/mono/packages/ui/node_modules/react")
        let found = find(f)
        #expect(found.count == 2)
        #expect(found["work/mono/node_modules"] != nil)
        let ui = found["work/mono/packages/ui/node_modules"]
        #expect(ui?.rebuildSource?.lockfile == f.path("work/mono/pnpm-lock.yaml"))
        #expect(ui?.rebuildSource?.toolID == "pnpm")
        #expect(ui?.projectPath == f.path("work/mono/packages/ui"))
    }

    @Test("A node_modules with no lockfile or manifest is found but has nothing to rebuild it")
    func orphan() {
        let f = Fixture()
        f.dir("work/extension/node_modules/x")
        let folder = find(f)["work/extension/node_modules"]
        #expect(folder != nil)
        #expect(folder?.rebuildSource == nil)
    }

    @Test("The folder itself says who installed it: .modules.yaml, .package-lock.json, Yarn state")
    func installMarkers() {
        let f = Fixture()
        f.file("work/a/package.json", text: "{}")
        f.file("work/a/node_modules/.modules.yaml", text: "{\n  \"storeDir\": \"\(f.path("store/v10"))\",\n}\n")
        f.dir("store/v10")
        f.file("work/b/package.json", text: "{}")
        f.file("work/b/node_modules/.package-lock.json", text: "{}")
        f.file("work/c/package.json", text: "{}")
        f.file("work/c/node_modules/.yarn-integrity", text: "{}")
        let found = find(f)
        #expect(found["work/a/node_modules"]?.installedBy == "pnpm")
        #expect(found["work/a/node_modules"]?.linkedStore == f.path("store/v10"))
        #expect(found["work/a/node_modules"]?.rebuildSource?.rebuildHint == "pnpm install")
        #expect(found["work/b/node_modules"]?.installedBy == "npm")
        #expect(found["work/c/node_modules"]?.installedBy == "yarn")
    }

    @Test("Other ecosystems: each folder only with its manifest next to it")
    func otherEcosystems() {
        let f = Fixture()
        f.file("work/py/pyproject.toml", text: "")
        f.file("work/py/uv.lock", text: "")
        f.file("work/py/.venv/pyvenv.cfg", text: "home = /usr/bin\n")
        f.dir("work/py/venv-not/lib")
        f.dir("work/notvenv/.venv/lib")
        f.file("work/rs/Cargo.toml", text: "")
        f.file("work/rs/Cargo.lock", text: "")
        f.file("work/rs/target/CACHEDIR.TAG", text: "")
        f.file("work/mvn/pom.xml", text: "")
        f.dir("work/mvn/target/classes")
        f.dir("work/plain/target/stuff")
        f.file("work/ios/Podfile", text: "")
        f.file("work/ios/Podfile.lock", text: "")
        f.dir("work/ios/Pods/Alamofire")
        f.file("work/php/composer.json", text: "{}")
        f.file("work/php/composer.lock", text: "{}")
        f.dir("work/php/vendor/monolog")
        f.file("work/gov/go.mod", text: "")
        f.file("work/gov/go.sum", text: "")
        f.file("work/gov/vendor/modules.txt", text: "")
        f.file("work/rb/Gemfile", text: "")
        f.file("work/rb/Gemfile.lock", text: "")
        f.dir("work/rb/vendor/bundle/ruby")
        f.file("work/gr/settings.gradle.kts", text: "")
        f.file("work/gr/build.gradle.kts", text: "")
        f.dir("work/gr/.gradle/8.5")
        f.dir("work/gr/build/classes")
        f.file("work/sw/Package.swift", text: "")
        f.file("work/sw/Package.resolved", text: "")
        f.dir("work/sw/.build/debug")
        f.file("work/web/package.json", text: "{}")
        f.dir("work/web/.next/cache")
        f.dir("work/web/.turbo")
        f.file("work/tox/tox.ini", text: "")
        f.dir("work/tox/.tox/py312")

        let found = find(f)
        let kinds = Dictionary(found.map { ($0.key, $0.value.kind) }, uniquingKeysWith: { a, _ in a })
        #expect(kinds == [
            "work/py/.venv": .pythonVirtualEnv, "work/rs/target": .cargoTarget, "work/mvn/target": .mavenTarget,
            "work/ios/Pods": .cocoaPods, "work/php/vendor": .composerVendor, "work/gov/vendor": .goVendor,
            "work/rb/vendor/bundle": .bundlerVendor, "work/gr/.gradle": .gradleProjectCache, "work/gr/build": .gradleBuild,
            "work/sw/.build": .swiftBuild, "work/web/.next": .nextBuild, "work/web/.turbo": .turboCache,
            "work/tox/.tox": .toxEnvironments,
        ])
        #expect(found["work/py/.venv"]?.rebuildSource?.toolID == "uv")
        #expect(found["work/rs/target"]?.rebuildSource?.lockfile == f.path("work/rs/Cargo.lock"))
        #expect(found["work/rb/vendor/bundle"]?.projectPath == f.path("work/rb"))
        #expect(found["work/rb/vendor/bundle"]?.rebuildSource?.lockfile == f.path("work/rb/Gemfile.lock"))
        #expect(found["work/ios/Pods"]?.rebuildSource?.toolID == "cocoapods")
    }

    @Test("Excluded paths, .git and app bundles are not entered; links are not followed")
    func skipping() {
        let f = Fixture()
        f.file("work/a/package.json", text: "{}")
        f.dir("work/a/node_modules/x")
        f.dir("work/.git/node_modules")
        f.dir("work/Some.app/Contents/node_modules")
        f.dir("work/cache/node_modules")
        f.dir("elsewhere/real/node_modules")
        f.symlink(f.path("elsewhere/real"), "work/linked")
        let found = find(f, excluded: [f.path("work/cache")])
        #expect(Array(found.keys) == ["work/a/node_modules"])
    }

    @Test("A root the caller names is searched even when it is an excluded path")
    func explicitRoot() {
        let f = Fixture()
        f.file("cache/x/package-lock.json", text: "{}")
        f.dir("cache/x/node_modules/y")
        let result = DependencyFinder(excludedPaths: [f.path("cache")]).find(in: [f.path("cache")])
        #expect(result.folders.map(\.path) == [f.path("cache/x/node_modules")])
    }

    @Test("The finder refuses / and walks nothing")
    func refusesRoot() {
        let result = DependencyFinder().find(in: ["/"])
        #expect(result.folders.isEmpty)
        #expect(result.directoriesVisited == 0)
    }
}

@Suite("Running installs and builds")
struct RunningJobTests {
    func job(_ args: [String], exe: String? = nil) -> RunningJob? {
        RunningJobDetector.detect(ProcessEntry(pid: 42, name: (args.first.map { ($0 as NSString).lastPathComponent }) ?? "",
                                               executablePath: exe, arguments: args, workingDirectory: "/w", startedAt: nil))
    }

    @Test("Scripts run by an interpreter are recognised", arguments: [
        (["node", "/u/.nvm/versions/node/v22/lib/node_modules/pnpm/bin/pnpm.cjs", "install"], "pnpm", "install"),
        (["node", "/u/.nvm/versions/node/v22/lib/node_modules/npm/bin/npm-cli.js", "ci"], "npm", "install"),
        (["node", "--max-old-space-size=4096", "/opt/homebrew/lib/node_modules/yarn/bin/yarn.js"], "yarn", "install"),
        (["/usr/bin/python3", "-m", "pip", "install", "requests"], "pip", "install"),
        (["python3.12", "-m", "pip", "download", "x"], "pip", "fetch"),
        (["/Users/u/.cargo/bin/cargo", "build", "--release"], "cargo", "build"),
        (["go", "mod", "download"], "go", "fetch"),
        (["/usr/local/go/bin/go", "build", "./..."], "go", "build"),
        (["uv", "pip", "install", "x"], "uv", "install"),
        (["bun", "install"], "bun", "install"),
        (["/usr/bin/java", "-Xmx2g", "-cp", "/x/gradle-wrapper.jar", "org.gradle.wrapper.GradleWrapperMain", "build"], "gradle", "build"),
        (["java", "-Xmx2g", "-Dfoo=bar", "-XX:+UseParallelGC", "--add-opens=a", "--add-opens=b", "-cp", "/g/gradle-launcher-8.5.jar"], "gradle", "build"),
        (["bundle", "install"], "bundler", "install"),
        (["pod", "install"], "cocoapods", "install"),
        (["/opt/homebrew/bin/brew", "upgrade"], "brew", "update"),
        (["swift-build", "build"], "swift", "build"),
        (["dotnet", "restore"], "dotnet", "install"),
    ])
    func recognised(args: [String], tool: String, action: String) {
        let j = job(args)
        #expect(j?.toolID == tool)
        #expect(j?.action == action)
        #expect(j?.workingDirectory == "/w")
    }

    @Test("Other processes are not jobs", arguments: [
        ["node", "server.js"], ["npm", "start"], ["pnpm", "dev"], ["cargo", "fmt"], ["go", "run", "."], ["python3", "app.py"],
        ["/Applications/Safari.app/Contents/MacOS/Safari"], ["node"], [],
    ])
    func notJobs(args: [String]) {
        #expect(job(args) == nil)
    }
}

@Suite("Last used, from evidence")
struct LastUsedTests {
    func folder(_ f: Fixture) -> DependencyFolder {
        f.file("p/package.json", text: "{}")
        f.file("p/pnpm-lock.yaml", text: "")
        f.file("p/node_modules/x/index.js", text: "x")
        return DependencyFinder.classify(path: f.path("p/node_modules"), name: "node_modules", root: f.root) ?? DependencyFolder(
            path: f.path("p/node_modules"), kind: .nodeModules, projectPath: f.path("p"), rebuildSource: nil, installedBy: nil, linkedStore: nil)
    }

    @Test("A process running in the project wins and is measured as now")
    func runningProcess() {
        let f = Fixture()
        let d = folder(f)
        let resolver = LastUsedResolver(processes: [ProcessEntry(pid: 7, name: "node", executablePath: "/x/node", arguments: [],
                                                                 workingDirectory: f.path("p/src"), startedAt: nil)])
        let used = resolver.lastUsed(of: d)
        #expect(used.evidence == .runningProcess(pid: 7, name: "node"))
        #expect(!used.date.isEstimated)
    }

    @Test("Otherwise the newest change outside the dependency folder")
    func modification() {
        let f = Fixture()
        let d = folder(f)
        f.file("p/src/app.ts", text: "x")
        f.setModified("p/package.json", secondsAgo: 86_400 * 30)
        f.setModified("p/pnpm-lock.yaml", secondsAgo: 86_400 * 30)
        f.setModified("p/src/app.ts", secondsAgo: 86_400 * 3)
        f.setModified("p/src", secondsAgo: 86_400 * 3)
        f.setModified("p/node_modules/x/index.js", secondsAgo: 0)
        let used = LastUsedResolver(processes: []).lastUsed(of: d)
        #expect(used.evidence == .modification(path: f.path("p/src/app.ts")))
        let age = Date().timeIntervalSince(used.date.value ?? .distantPast)
        #expect(abs(age - 86_400 * 3) < 120)
        #expect(!used.date.isEstimated)
    }

    @Test("Git activity is found through a worktree's .git file")
    func gitActivity() {
        let f = Fixture()
        f.file("repo/.git/worktrees/w/HEAD", text: "ref: refs/heads/x\n")
        f.file("w/.git", text: "gitdir: \(f.path("repo/.git/worktrees/w"))\n")
        let git = LastUsedResolver(processes: []).gitActivity(above: f.path("w/sub"))
        #expect(git?.path == f.path("repo/.git/worktrees/w/HEAD"))
    }

    @Test("Access time alone is an estimate")
    func accessOnly() {
        let f = Fixture()
        f.dir("q/node_modules")
        let d = DependencyFolder(path: f.path("q/node_modules"), kind: .nodeModules, projectPath: f.path("q/node_modules"),
                                 rebuildSource: nil, installedBy: nil, linkedStore: nil)
        var resolver = LastUsedResolver(processes: [])
        resolver.modificationEntryLimit = 0
        let used = resolver.lastUsed(of: d)
        if case .gitActivity = used.evidence { return } // the temporary folder sits inside a repository on some machines
        #expect(used.evidence == .accessTime(path: f.path("q/node_modules")))
        #expect(used.date.isEstimated)
    }

    @Test("Toolchains: running binary now, else access time of the executable as an estimate")
    func toolchains() {
        let f = Fixture()
        f.file("nvm/v22/bin/node", text: "", executable: true)
        let t = Toolchain(managerID: "nvm", runtime: "node", ecosystem: .javascript, version: DetectedVersion(version: "22", source: ""),
                          path: f.path("nvm/v22"), executablePath: f.path("nvm/v22/bin/node"), isDefault: false)
        let running = LastUsedResolver(processes: [ProcessEntry(pid: 1, name: "node", executablePath: f.path("nvm/v22/bin/node"),
                                                                arguments: [], workingDirectory: nil, startedAt: nil)])
        #expect(running.lastUsed(of: t).evidence == .runningProcess(pid: 1, name: "node"))
        let idle = LastUsedResolver(processes: []).lastUsed(of: t)
        #expect(idle.date.isEstimated)
        #expect(idle.evidence == .accessTime(path: f.path("nvm/v22/bin/node")))
    }
}

@Suite("Command line")
struct PackagesCLITests {
    @Test("Arguments parse")
    func parse() throws {
        let o = try PackagesCLI.parse(["deps", "--root", "/tmp", "--root", "/usr", "--json", "--with-stores", "--count", "5"])
        #expect(o.command == "deps")
        #expect(o.roots == ["/tmp", "/usr"])
        #expect(o.json && o.withStores)
        #expect(o.count == 5)
        #expect(try PackagesCLI.parse(["caches", "--no-size"]).measure == false)
        #expect(try PackagesCLI.parse([]).command == "help")
        #expect(throws: PackagesUsageError.self) { try PackagesCLI.parse(["deps", "--bogus"]) }
        #expect(throws: PackagesUsageError.self) { try PackagesCLI.parse(["deps", "--root"]) }
        #expect(throws: PackagesUsageError.self) { try PackagesCLI.parse(["vitals"]) }
    }

    @Test("Without measuring, the caches line names no total instead of 0 B")
    func cachesSummaryWithoutSizes() {
        let unmeasured = PackagesCLI.cachesSummaryLine(count: 7, total: nil)
        #expect(unmeasured == "7 caches, sizes not measured. Clean-up commands are shown, never run, by this command.")
        let measured = PackagesCLI.cachesSummaryLine(count: 7, total: 2_500_000_000)
        #expect(measured == "7 caches, \(Format.diskBytes(2_500_000_000).text) in total. Clean-up commands are shown, never run, by this command.")
    }
}

/// Counts how often the process table is read.
final class CountingProcesses: ProcessListing, @unchecked Sendable {
    private let count = Mutex(0)
    var reads: Int { count.withLock { $0 } }
    func processes() -> [ProcessEntry] {
        count.withLock { $0 += 1 }
        return []
    }
}

@Suite("Nothing runs unless asked")
struct IdleTests {
    @Test("Creating a scanner reads nothing, runs nothing and walks nothing until a method is called")
    func idleUntilAsked() async throws {
        let f = Fixture()
        let (base, runner) = makeMachine(f)
        let processes = CountingProcesses()
        var env = base
        env.processList = processes
        let scanner = PackagesScanner(environment: env, sizeScanner: SizeScanner(useEventLog: false))
        let sizes = SizeScanner()
        try await Task.sleep(for: .milliseconds(500))
        #expect(runner.calls.isEmpty)
        #expect(processes.reads == 0)
        #expect(await sizes.cache.entries.isEmpty)
        #expect(await scanner.sizeScanner.cache.entries.isEmpty)

        // The first explicit call does the work, once.
        _ = await scanner.detect()
        let afterDetect = runner.calls.count
        #expect(afterDetect > 0)
        _ = await scanner.detect()
        #expect(runner.calls.count == afterDetect, "detect() is cached for the scanner")
        #expect(processes.reads == 0, "detecting tools does not read the process table")
    }
}
