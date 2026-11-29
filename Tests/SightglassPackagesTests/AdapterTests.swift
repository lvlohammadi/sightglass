import Foundation
import SightglassEngine
import Testing
@testable import SightglassPackages

/// A fake Mac with one of everything, inside a fixture. `home/` is the home folder and `sys/` stands for `/`.
func makeMachine(_ f: Fixture, npmVersion: String = "11.2.0") -> (MachineEnvironment, FakeRunner) {
    // JavaScript: nvm with two Nodes, npm and pnpm installed into the default one.
    for v in ["22.11.0", "24.1.0"] { f.file("home/.nvm/versions/node/v\(v)/bin/node", text: "", executable: true) }
    f.file("home/.nvm/alias/default", text: "22\n")
    f.file("home/.nvm/versions/node/v22.11.0/lib/node_modules/npm/package.json", text: #"{"name":"npm","version":"\#(npmVersion)"}"#)
    f.file("home/.nvm/versions/node/v22.11.0/lib/node_modules/npm/bin/npm-cli.js", text: "", executable: true)
    f.symlink("../lib/node_modules/npm/bin/npm-cli.js", "home/.nvm/versions/node/v22.11.0/bin/npm")
    f.file("home/.nvm/versions/node/v22.11.0/lib/node_modules/pnpm/package.json", text: #"{"name":"pnpm","version":"10.5.2"}"#)
    f.file("home/.nvm/versions/node/v22.11.0/lib/node_modules/pnpm/bin/pnpm.cjs", text: "", executable: true)
    f.symlink("../lib/node_modules/pnpm/bin/pnpm.cjs", "home/.nvm/versions/node/v22.11.0/bin/pnpm")
    f.dir("home/.nvm/.cache/bin")
    f.dir("home/Library/pnpm/store/v10/files")
    f.dir("home/Library/pnpm/store/v3/files")
    f.dir("home/Library/Caches/pnpm/metadata-v1.3")
    f.dir("home/.npm/_cacache/index-v5")
    f.dir("home/.npm/_npx/abc")
    f.dir("home/Library/Caches/Yarn/v6")
    f.file("home/bin/yarn", text: "", executable: true)
    f.file("home/.bun/bin/bun", text: "", executable: true)
    f.dir("home/.bun/install/cache")
    f.file("home/.deno/bin/deno", text: "", executable: true)
    f.dir("home/Library/Caches/deno/deps")
    f.file("home/bin/corepack", text: "", executable: true)
    f.dir("home/.cache/node/corepack/v1")
    f.file("home/Library/Application Support/fnm/node-versions/v20.1.0/installation/bin/node", text: "", executable: true)
    f.symlink(f.path("home/Library/Application Support/fnm/node-versions/v20.1.0/installation"), "home/Library/Application Support/fnm/aliases/default")
    f.file("home/bin/fnm", text: "", executable: true)
    f.file("home/.volta/tools/image/node/18.20.0/bin/node", text: "", executable: true)
    f.file("home/.volta/tools/user/platform.json", text: #"{"node":{"runtime":"18.20.0","npm":null}}"#)
    f.file("home/.local/share/mise/installs/node/21.0.0/bin/node", text: "", executable: true)
    f.file("home/bin/mise", text: "", executable: true)
    f.file("home/.asdf/installs/nodejs/19.0.0/bin/node", text: "", executable: true)
    f.file("home/bin/asdf", text: "", executable: true)

    // Python.
    f.file("sys/Library/Frameworks/Python.framework/Versions/3.12/bin/python3", text: "", executable: true)
    let plist = NSDictionary(dictionary: ["CFBundleShortVersionString": "3.12.4"])
    f.dir("sys/Library/Frameworks/Python.framework/Versions/3.12/Resources")
    plist.write(toFile: f.path("sys/Library/Frameworks/Python.framework/Versions/3.12/Resources/Info.plist"), atomically: true)
    f.file("home/.pyenv/versions/3.11.9/bin/python", text: "", executable: true)
    f.file("home/.pyenv/version", text: "3.11.9\n")
    f.file("home/bin/pyenv", text: "", executable: true)
    f.file("home/bin/pip3", text: "", executable: true)
    f.dir("home/Library/Caches/pip/http-v2")
    f.file("home/bin/uv", text: "", executable: true)
    f.dir("home/.cache/uv/wheels-v5")
    f.file("home/bin/poetry", text: "", executable: true)
    f.dir("home/Library/Caches/pypoetry/cache")
    f.file("home/miniconda3/bin/conda", text: "", executable: true)
    f.dir("home/miniconda3/pkgs")

    // Rust.
    f.file("home/.cargo/bin/cargo", text: "", executable: true)
    f.file("home/.cargo/bin/rustup", text: "", executable: true)
    f.dir("home/.cargo/registry/cache")
    f.dir("home/.cargo/git/db")
    f.file("home/.rustup/settings.toml", text: "version = \"12\"\ndefault_toolchain = \"stable-aarch64-apple-darwin\"\n")
    f.file("home/.rustup/toolchains/stable-aarch64-apple-darwin/lib/rustlib/multirust-channel-manifest.toml",
           text: "[pkg.cargo]\nversion = \"0.91.0 (abc 2025-07-30)\"\n[pkg.rustc]\nversion = \"1.90.0 (1159e78c4 2025-09-14)\"\n")
    f.file("home/.rustup/toolchains/stable-aarch64-apple-darwin/bin/rustc", text: "", executable: true)

    // Go.
    f.file("sys/usr/local/go/VERSION", text: "go1.25.6\ntime 2026-01-08T21:56:04Z\n")
    f.file("sys/usr/local/go/bin/go", text: "", executable: true)
    f.dir("home/go/pkg/mod/cache/download")
    f.file("home/go/pkg/mod/golang.org/toolchain@v0.0.1-go1.26.0.darwin-arm64/bin/go", text: "", executable: true)
    f.dir("home/Library/Caches/go-build/00")

    // Java and Kotlin.
    f.file("sys/Library/Java/JavaVirtualMachines/temurin-17.jdk/Contents/Home/release", text: "IMPLEMENTOR=\"Eclipse\"\nJAVA_VERSION=\"17.0.9\"\n")
    f.dir("home/.gradle/wrapper/dists/gradle-8.14.3-bin/abc")
    f.dir("home/.gradle/caches/modules-2")
    f.dir("home/.m2/repository/com")

    // Ruby, PHP, .NET.
    f.file("home/.rbenv/versions/3.3.0/bin/ruby", text: "", executable: true)
    f.file("home/.rbenv/version", text: "3.3.0\n")
    f.file("home/bin/rbenv", text: "", executable: true)
    f.dir("home/.gem/ruby/3.3.0")
    f.file("home/bin/composer", text: "", executable: true)
    f.dir("home/Library/Caches/composer/files")
    f.dir("home/.dotnet/sdk/8.0.100")
    f.file("home/bin/dotnet", text: "", executable: true)
    f.dir("home/.nuget/packages/newtonsoft.json")

    // Swift and Apple: Command Line Tools, Xcode, CocoaPods from Homebrew.
    f.dir("sys/Library/Developer/CommandLineTools/usr/bin")
    f.file("sys/usr/bin/swift", text: "", executable: true)
    f.file("sys/usr/bin/xcrun", text: "", executable: true)
    f.file("sys/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild", text: "", executable: true)
    NSDictionary(dictionary: ["CFBundleShortVersionString": "27.2"]).write(toFile: f.path("sys/Applications/Xcode.app/Contents/Info.plist"), atomically: true)
    f.dir("sys/Applications/Xcode-beta.app/Contents")
    f.dir("home/Library/Caches/org.swift.swiftpm/manifests")
    f.dir("home/Library/Developer/Xcode/DerivedData/App-abc")
    f.dir("home/Library/Developer/Xcode/DerivedData/ModuleCache.noindex/ABC")
    f.dir("home/Library/Developer/Xcode/iOS DeviceSupport/18.0 (22A3354)")
    f.dir("home/Library/Developer/Xcode/watchOS DeviceSupport/11.0")
    f.dir("home/Library/Developer/Xcode/Archives/2026-11-29")
    f.dir("home/Library/Developer/DVTDownloads")
    f.dir("home/Library/Developer/XCTestDevices")
    f.dir("home/Library/Developer/CoreSimulator/Caches/dyld")
    f.dir("home/Library/Caches/com.apple.dt.Xcode")
    f.dir("usercache/clang/ModuleCache/XYZ")
    f.dir("usercache/com.apple.dt.Xcode")
    f.dir("sys/Library/Developer/CoreSimulator/Images")
    f.file("home/Library/Developer/CoreSimulator/Devices/11111111-2222-3333-4444-555555555555/device.plist", text: "")
    f.file("home/Library/Developer/CoreSimulator/Devices/66666666-2222-3333-4444-555555555555/device.plist", text: "")
    f.file("home/Library/Developer/CoreSimulator/Devices/device_set.plist", text: "")
    f.dir("home/Library/Developer/CoreSimulator/Devices/.cache")
    f.file("sys/opt/homebrew/Cellar/cocoapods/1.16.2_1/bin/pod", text: "", executable: true)
    f.symlink("../Cellar/cocoapods/1.16.2_1/bin/pod", "sys/opt/homebrew/bin/pod")
    f.dir("home/Library/Caches/CocoaPods/Pods")

    // Homebrew.
    f.file("sys/opt/homebrew/bin/brew", text: "", executable: true)
    f.dir("sys/opt/homebrew/Cellar/node/26.0.0/bin")
    f.dir("sys/opt/homebrew/Cellar/python@3.13/3.13.5_1/bin")
    f.dir("sys/opt/homebrew/Cellar/go/1.25.0/bin")
    f.dir("sys/opt/homebrew/Cellar/gost/2.11.5/bin")
    f.dir("sys/opt/homebrew/Caskroom/some-app")
    f.dir("home/Library/Caches/Homebrew/downloads")

    // Test browsers.
    f.dir("home/Library/Caches/ms-playwright/chromium-1248/chrome-mac")
    f.dir("home/Library/Caches/ms-playwright/firefox-1555/firefox")
    f.dir("home/Library/Caches/ms-playwright/.links")
    f.dir("home/.cache/puppeteer/chrome/mac_arm-131.0.6778.85")

    let runner = FakeRunner([
        "bun --version": CommandResult(status: 0, output: "1.2.3\n"),
        "deno --version": CommandResult(status: 0, output: "deno 2.1.4 (stable, release, aarch64-apple-darwin)\n"),
        "yarn --version": CommandResult(status: 0, output: "1.22.22\n"),
        "pip3 --version": CommandResult(status: 0, output: "pip 24.0 from /x/site-packages/pip (python 3.12)\n"),
        "rustup --version": CommandResult(status: 0, output: "rustup 1.28.2 (e4f3ad6f8 2025-04-28)\n"),
        "swift --version": CommandResult(status: 0, output: "swift-driver version: 1.148.6 Apple Swift version 6.4.2 (swiftlang-6.4.2)\n"),
        "brew --version": CommandResult(status: 0, output: "Homebrew 4.5.0\n"),
        "composer --version": CommandResult(status: 0, output: "Composer version 2.7.1 2024-02-09 15:26:28\n"),
        "dotnet --version": CommandResult(status: 0, output: "8.0.100\n"),
    ])
    return (f.environment(runner: runner), runner)
}

@Suite("Adapters detect on fixtures")
struct AdapterTests {
    func findings(_ adapter: any EcosystemAdapter, npmVersion: String = "11.2.0") -> (AdapterFindings, FakeRunner, Fixture) {
        let f = Fixture()
        let (env, runner) = makeMachine(f, npmVersion: npmVersion)
        return (adapter.inspect(env), runner, f)
    }

    @Test("An empty Mac: every adapter finds nothing and runs nothing")
    func emptyMachine() {
        let f = Fixture()
        let runner = FakeRunner()
        let env = f.environment(runner: runner)
        for adapter in Adapters.all {
            #expect(adapter.inspect(env).isEmpty, "\(adapter.ecosystem) found something on an empty Mac")
        }
        #expect(runner.calls.isEmpty)
    }

    @Test("JavaScript: nvm, fnm, Volta, mise and asdf versions, npm and pnpm versions from package.json")
    func javascript() {
        let (r, runner, f) = findings(JavaScriptAdapter())
        let nodes = r.toolchains.map { "\($0.managerID) \($0.version.version)\($0.isDefault ? " default" : "")" }.sorted()
        #expect(nodes == ["asdf 19.0.0", "fnm 20.1.0 default", "mise 21.0.0", "nvm 22.11.0 default", "nvm 24.1.0", "volta 18.20.0 default"])
        let tools = Dictionary(r.tools.map { ($0.id, $0.version.value?.version ?? "?") }, uniquingKeysWith: { a, _ in a })
        #expect(tools["node"] == "22.11.0")
        #expect(tools["npm"] == "11.2.0")
        #expect(tools["pnpm"] == "10.5.2")
        #expect(tools["bun"] == "1.2.3")
        #expect(tools["deno"] == "2.1.4")
        #expect(r.tools.first { $0.id == "npm" }?.version.value?.source.contains("package.json") == true)
        let ids = Set(r.caches.map(\.id))
        #expect(ids.isSuperset(of: ["npm.cache", "npm.npx", "pnpm.store.v10", "pnpm.store.v3", "pnpm.metadata", "yarn.cache", "bun.cache",
                                    "deno.cache", "corepack.cache", "nvm.cache"]))
        // Only tools without a version file were asked for --version.
        let asked = Set(runner.calls.map { ($0.0 as NSString).lastPathComponent })
        #expect(asked.isSubset(of: ["bun", "deno", "yarn", "corepack"]))
        _ = f
    }

    @Test("pnpm: only the store of the installed pnpm gets `pnpm store prune`")
    func pnpmStores() {
        let (r, _, _) = findings(JavaScriptAdapter())
        let v10 = r.caches.first { $0.id == "pnpm.store.v10" }
        let v3 = r.caches.first { $0.id == "pnpm.store.v3" }
        #expect(v10?.cleanCommand?.arguments == ["store", "prune"])
        #expect(v10?.cleanCommand?.executable.hasSuffix("/bin/pnpm") == true)
        #expect(v3?.cleanCommand == nil)
        #expect(v3?.noCommandReason?.contains("another pnpm version") == true)
        #expect(JavaScriptAdapter.pnpmStoreVersion(forMajor: 9) == "v3")
        #expect(JavaScriptAdapter.pnpmStoreVersion(forMajor: 10) == "v10")
        #expect(JavaScriptAdapter.pnpmStoreVersion(forMajor: 11) == "v11")
        #expect(JavaScriptAdapter.pnpmStoreVersion(forMajor: 6) == nil)
    }

    @Test("npx clean-up needs npm 11 or later")
    func npxNeedsNpm11() {
        let (old, _, _) = findings(JavaScriptAdapter(), npmVersion: "10.9.0")
        #expect(old.caches.first { $0.id == "npm.npx" }?.cleanCommand == nil)
        let (new, _, _) = findings(JavaScriptAdapter(), npmVersion: "11.0.0")
        #expect(new.caches.first { $0.id == "npm.npx" }?.cleanCommand?.arguments == ["cache", "npx", "rm"])
    }

    @Test("nvm aliases resolve like nvm does")
    func nvmAliases() {
        let f = Fixture()
        let env = f.environment()
        let base = f.dir("nvm")
        f.file("nvm/alias/default", text: "lts/*\n")
        f.file("nvm/alias/lts/*", text: "lts/iron\n")
        f.file("nvm/alias/lts/iron", text: "v20.18.0\n")
        let installed = ["20.18.0", "20.11.1", "22.11.0"]
        #expect(JavaScriptAdapter.resolveNVMAlias("default", base: base, installed: installed, env: env) == "20.18.0")
        #expect(JavaScriptAdapter.resolveNVMAlias("22", base: base, installed: installed, env: env) == "22.11.0")
        #expect(JavaScriptAdapter.resolveNVMAlias("20", base: base, installed: installed, env: env) == "20.18.0")
        #expect(JavaScriptAdapter.resolveNVMAlias("node", base: base, installed: installed, env: env) == "22.11.0")
        #expect(JavaScriptAdapter.resolveNVMAlias("v20.11.1", base: base, installed: installed, env: env) == "20.11.1")
        #expect(JavaScriptAdapter.resolveNVMAlias("18", base: base, installed: installed, env: env) == nil)
    }

    @Test("Python: python.org, pyenv, pip, uv, Poetry, Conda")
    func python() {
        let (r, _, _) = findings(PythonAdapter())
        let versions = r.toolchains.map { "\($0.managerID) \($0.version.version)" }.sorted()
        #expect(versions == ["pyenv 3.11.9", "python.org 3.12.4"])
        #expect(r.toolchains.first { $0.managerID == "pyenv" }?.isDefault == true)
        #expect(r.tools.first { $0.id == "pip" }?.version.value?.version == "24.0")
        #expect(Set(r.caches.map(\.id)) == ["pip.cache", "uv.cache", "poetry.cache", "conda.pkgs.miniconda3"])
    }

    @Test("Rust: rustup toolchain version from its manifest; Cargo reports the toolchain version")
    func rust() {
        let (r, _, _) = findings(RustAdapter())
        let toolchain = r.toolchains.first
        #expect(toolchain?.version.version == "1.90.0")
        #expect(toolchain?.isDefault == true)
        #expect(r.tools.first { $0.id == "cargo" }?.version.value?.version == "1.90.0")
        #expect(r.tools.first { $0.id == "rustup" }?.version.value?.version == "1.28.2")
        #expect(Set(r.caches.map(\.id)) == ["cargo.registry", "cargo.git", "rustup.toolchains"])
        #expect(r.caches.allSatisfy { $0.cleanCommand == nil && $0.noCommandReason != nil })
    }

    @Test("Go: GOROOT/VERSION, downloaded toolchains, both caches")
    func go() {
        let (r, runner, _) = findings(GoAdapter())
        #expect(r.tools.first?.version.value?.version == "1.25.6")
        #expect(r.toolchains.map(\.version.version).sorted() == ["1.25.6", "1.26.0"])
        #expect(Set(r.caches.map(\.id)) == ["go.modcache", "go.buildcache"])
        #expect(runner.calls.isEmpty, "Go's version is read from GOROOT/VERSION, not by running go")
    }

    @Test("Go: GOPATH and GOMODCACHE move the module cache")
    func goVariables() {
        let f = Fixture()
        f.dir("elsewhere/mod")
        let env = f.environment(variables: ["GOMODCACHE": f.path("elsewhere/mod"), "PATH": ""])
        let cache = GoAdapter().inspect(env).caches.first { $0.id == "go.modcache" }
        #expect(cache?.path == f.path("elsewhere/mod"))
        #expect(cache?.locationSource == "GOMODCACHE")
    }

    @Test("Java and Kotlin: JDK release files, Gradle distributions, caches")
    func jvm() {
        let (r, _, _) = findings(JVMAdapter())
        #expect(r.toolchains.map { "\($0.managerID) \($0.version.version)" }.sorted() == ["gradle wrapper 8.14.3", "system 17.0.9"])
        #expect(Set(r.caches.map(\.id)) == ["gradle.caches", "gradle.wrapper", "maven.repository"])
        #expect(JVMAdapter.gradleVersion(folderName: "gradle-8.5-all") == "8.5")
        #expect(JVMAdapter.gradleVersion(folderName: "gradle-7.5.1-bin") == "7.5.1")
        #expect(JVMAdapter.gradleVersion(folderName: "something") == nil)
    }

    @Test("Ruby, PHP and .NET")
    func rubyPHPDotNet() {
        let (ruby, _, _) = findings(RubyAdapter())
        #expect(ruby.toolchains.map(\.version.version) == ["3.3.0"])
        #expect(ruby.toolchains.first?.isDefault == true)
        #expect(ruby.caches.map(\.id) == ["gem.user"])
        let (php, _, _) = findings(PHPAdapter())
        #expect(php.tools.first { $0.id == "composer" }?.version.value?.version == "2.7.1")
        #expect(php.caches.map(\.id) == ["composer.cache"])
        let (dotnet, _, _) = findings(DotNetAdapter())
        #expect(dotnet.toolchains.map(\.version.version) == ["8.0.100"])
        #expect(dotnet.caches.map(\.id) == ["nuget.packages"])
    }

    @Test("Swift and Apple: Swift version, Xcode only with xcodebuild, CocoaPods from the Cellar")
    func apple() {
        let (r, _, _) = findings(AppleAdapter())
        #expect(r.tools.first { $0.id == "swift" }?.version.value?.version == "6.4.2")
        #expect(r.tools.first { $0.id == "cocoapods" }?.version.value?.version == "1.16.2")
        #expect(r.toolchains.map(\.runtime) == ["xcode (Xcode.app)"], "An Xcode bundle without xcodebuild is not an install")
        #expect(r.toolchains.first?.version.version == "27.2")
        #expect(Set(r.caches.map(\.id)) == [
            "swiftpm.cache", "cocoapods.cache", "xcode.deriveddata", "xcode.modulecache", "clang.modulecache", "xcode.usercache",
            "xcode.caches", "xcode.devicesupport.ios", "xcode.devicesupport.watchos", "xcode.archives", "xcode.downloads",
            "simulator.testdevices", "simulator.caches", "simulator.runtimes", "simulator.devices",
        ])
        // Only simulator devices have a tool command; everything else says why not.
        for cache in r.caches where cache.id != "simulator.devices" && cache.id != "swiftpm.cache" && cache.id != "cocoapods.cache" {
            #expect(cache.cleanCommand == nil && cache.noCommandReason != nil, "\(cache.id)")
        }
        // Two folders hold a device.plist; device_set.plist and .cache are not devices.
        #expect(r.caches.first { $0.id == "simulator.devices" }?.itemCount == 2)
        // The module cache lies inside DerivedData and is left out of totals.
        let outer = Set(PackagesScanner.outermost(r.caches).map(\.id))
        #expect(!outer.contains("xcode.modulecache"))
        #expect(outer.contains("xcode.deriveddata"))
    }

    @Test("Homebrew: runtime formulae become toolchains, others do not")
    func homebrew() {
        let (r, _, _) = findings(HomebrewAdapter())
        #expect(r.toolchains.map { "\($0.runtime) \($0.version.version)" }.sorted()
                == ["go (go) 1.25.0", "node (node) 26.0.0", "python (python@3.13) 3.13.5"])
        #expect(r.tools.first?.version.value?.version == "4.5.0")
        #expect(Set(r.caches.map(\.id)) == ["homebrew.cache", "homebrew.cellar", "homebrew.caskroom"])
        #expect(HomebrewAdapter.runtimeFormula("gost") == nil)
        #expect(HomebrewAdapter.runtimeFormula("node@22")?.runtime == "node")
        #expect(HomebrewAdapter.runtimeFormula("openjdk@17")?.runtime == "java")
    }

    @Test("Test browsers: one toolchain per browser build")
    func testBrowsers() {
        let (r, _, _) = findings(TestBrowsersAdapter())
        #expect(r.toolchains.map { "\($0.managerID) \($0.runtime) \($0.version.version)" }.sorted()
                == ["playwright chromium 1248", "playwright firefox 1555", "puppeteer chrome 131.0.6778.85"])
        #expect(Set(r.caches.map(\.id)) == ["playwright.browsers", "puppeteer.browsers"])
    }

    @Test("Version text parsing")
    func versionText() {
        #expect(VersionText.first(in: "v22.11.0") == "22.11.0")
        #expect(VersionText.first(in: "go version go1.25.6 darwin/arm64") == "1.25.6")
        #expect(VersionText.first(in: "ruby 2.6.10p210 (2022-04-12)") == "2.6.10")
        #expect(VersionText.first(in: "pnpm 10.0.0-rc.1") == "10.0.0-rc.1")
        #expect(VersionText.isOlder("9.9.9", than: "10.0.0"))
        #expect(!VersionText.isOlder("22.11.0", than: "22.2.0"))
    }
}

@Suite("Clean-up commands are built correctly for every tool")
struct CommandConstructionTests {
    @Test("Every cache command: executable and exact arguments")
    func cacheCommands() {
        let f = Fixture()
        let (env, runner) = makeMachine(f)
        var all = AdapterFindings()
        for adapter in Adapters.all { all.merge(adapter.inspect(env)) }
        let commands = Dictionary(all.caches.compactMap { c in c.cleanCommand.map { (c.id, $0) } }, uniquingKeysWith: { a, _ in a })
        func args(_ id: String) -> [String]? { commands[id]?.arguments }
        func exe(_ id: String) -> String? { commands[id].map { ($0.executable as NSString).lastPathComponent } }

        #expect(exe("npm.cache") == "npm" && args("npm.cache") == ["cache", "clean", "--force"])
        #expect(exe("npm.npx") == "npm" && args("npm.npx") == ["cache", "npx", "rm"])
        #expect(exe("pnpm.store.v10") == "pnpm" && args("pnpm.store.v10") == ["store", "prune"])
        #expect(exe("yarn.cache") == "yarn" && args("yarn.cache") == ["cache", "clean"])
        #expect(exe("bun.cache") == "bun" && args("bun.cache") == ["pm", "cache", "rm"])
        #expect(exe("deno.cache") == "deno" && args("deno.cache") == ["clean"])
        #expect(exe("corepack.cache") == "corepack" && args("corepack.cache") == ["cache", "clean"])
        #expect(exe("pip.cache") == "pip3" && args("pip.cache") == ["cache", "purge"])
        #expect(exe("uv.cache") == "uv" && args("uv.cache") == ["cache", "clean"])
        #expect(exe("poetry.cache") == "poetry" && args("poetry.cache") == ["cache", "clear", "PyPI", "--all", "--no-interaction"])
        #expect(exe("conda.pkgs.miniconda3") == "conda" && args("conda.pkgs.miniconda3") == ["clean", "--all", "--yes"])
        #expect(exe("go.modcache") == "go" && args("go.modcache") == ["clean", "-modcache"])
        #expect(exe("go.buildcache") == "go" && args("go.buildcache") == ["clean", "-cache"])
        #expect(exe("composer.cache") == "composer" && args("composer.cache") == ["clear-cache"])
        #expect(exe("nuget.packages") == "dotnet" && args("nuget.packages") == ["nuget", "locals", "all", "--clear"])
        #expect(exe("swiftpm.cache") == "swift" && args("swiftpm.cache") == ["package", "purge-cache"])
        #expect(exe("cocoapods.cache") == "pod" && args("cocoapods.cache") == ["cache", "clean", "--all"])
        #expect(exe("simulator.devices") == "xcrun" && args("simulator.devices") == ["simctl", "delete", "unavailable"])
        #expect(exe("homebrew.cache") == "brew" && args("homebrew.cache") == ["cleanup", "--prune=all"])

        // Every cache either has a command or says why not; every command's executable exists.
        for cache in all.caches {
            #expect((cache.cleanCommand != nil) != (cache.noCommandReason != nil), "\(cache.id)")
            if let c = cache.cleanCommand { #expect(env.isExecutable(c.executable), "\(c.executable)") }
        }
        // Building commands never runs them.
        #expect(!runner.calls.contains { $0.1.contains("clean") || $0.1.contains("prune") || $0.1.contains("purge") })
    }

    @Test("Every uninstall command: manager and exact arguments")
    func uninstallCommands() {
        let f = Fixture()
        let (env, _) = makeMachine(f)
        var all = AdapterFindings()
        for adapter in Adapters.all { all.merge(adapter.inspect(env)) }
        func command(_ manager: String) -> [String]? {
            all.toolchains.first { $0.managerID == manager }?.uninstallCommand.map { [($0.executable as NSString).lastPathComponent] + $0.arguments }
        }
        #expect(command("fnm") == ["fnm", "uninstall", "20.1.0"])
        #expect(command("mise") == ["mise", "uninstall", "node@21.0.0"])
        #expect(command("asdf") == ["asdf", "uninstall", "nodejs", "19.0.0"])
        #expect(command("pyenv") == ["pyenv", "uninstall", "-f", "3.11.9"])
        #expect(command("rbenv") == ["rbenv", "uninstall", "-f", "3.3.0"])
        #expect(command("rustup") == ["rustup", "toolchain", "uninstall", "stable-aarch64-apple-darwin"])
        #expect(command("nvm") == nil, "nvm is a shell function")
    }

    @Test("Display strings quote what a shell would split")
    func displayString() {
        let c = ToolCommand(executable: "/Users/a b/bin/npm", arguments: ["cache", "it's"], effect: "")
        #expect(c.displayString == "'/Users/a b/bin/npm' cache 'it'\\''s'")
    }
}
