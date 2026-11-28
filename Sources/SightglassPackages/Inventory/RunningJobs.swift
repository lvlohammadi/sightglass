import Foundation

/// Recognises installs and builds in the process list.
///
/// Many tools are scripts run by an interpreter (`node …/pnpm.cjs install`, `python -m pip install`,
/// `java … GradleWrapperMain`), so the tool is looked for in the executable name and in the first
/// arguments, and the action in the words after it.
public enum RunningJobDetector {
    struct Pattern {
        var toolID: String
        var ecosystem: Ecosystem
        /// Names of the executable or script that identify the tool.
        var names: Set<String>
        /// Subcommand → action. An empty key matches a bare invocation (`yarn` alone installs).
        var actions: [String: String]
        /// When true, any invocation counts and the action is fixed (a Gradle daemon is a build).
        var anyInvocation: String? = nil
        /// Two-word subcommands ("mod download", "pip install").
        var pairs: [String: String] = [:]
    }

    static let installWords = ["install": "install", "i": "install", "ci": "install", "add": "install", "update": "update",
                               "up": "update", "upgrade": "update", "rebuild": "build", "dedupe": "install", "fetch": "fetch"]

    static let patterns: [Pattern] = [
        Pattern(toolID: "npm", ecosystem: .javascript, names: ["npm", "npm-cli.js"], actions: installWords.merging(["run-script": "run"]) { a, _ in a },
                pairs: ["run build": "build"]),
        Pattern(toolID: "pnpm", ecosystem: .javascript, names: ["pnpm", "pnpm.cjs", "pnpm.mjs", "pnpm.js"], actions: installWords,
                pairs: ["run build": "build", "store prune": "store prune"]),
        Pattern(toolID: "yarn", ecosystem: .javascript, names: ["yarn", "yarn.js", "yarn.cjs"],
                actions: installWords.merging(["": "install", "build": "build"]) { a, _ in a }),
        Pattern(toolID: "bun", ecosystem: .javascript, names: ["bun"], actions: installWords.merging(["build": "build"]) { a, _ in a }),
        Pattern(toolID: "deno", ecosystem: .javascript, names: ["deno"], actions: ["install": "install", "cache": "fetch", "compile": "build"]),
        Pattern(toolID: "pip", ecosystem: .python, names: ["pip", "pip3"], actions: ["install": "install", "download": "fetch", "wheel": "build"]),
        Pattern(toolID: "uv", ecosystem: .python, names: ["uv"], actions: ["sync": "install", "add": "install", "lock": "fetch", "build": "build"],
                pairs: ["pip install": "install", "pip sync": "install", "tool install": "install", "python install": "install"]),
        Pattern(toolID: "poetry", ecosystem: .python, names: ["poetry"], actions: ["install": "install", "add": "install", "update": "update",
                                                                                   "lock": "fetch", "build": "build"]),
        Pattern(toolID: "pipx", ecosystem: .python, names: ["pipx"], actions: ["install": "install", "upgrade": "update", "reinstall": "install"]),
        Pattern(toolID: "conda", ecosystem: .python, names: ["conda", "mamba"], actions: ["install": "install", "create": "install", "update": "update"]),
        Pattern(toolID: "cargo", ecosystem: .rust, names: ["cargo"], actions: ["build": "build", "b": "build", "check": "build", "install": "install",
                                                                              "fetch": "fetch", "test": "test", "t": "test", "run": "build"]),
        Pattern(toolID: "rustup", ecosystem: .rust, names: ["rustup"], actions: ["update": "update", "install": "install"],
                pairs: ["toolchain install": "install"]),
        Pattern(toolID: "go", ecosystem: .go, names: ["go"], actions: ["build": "build", "install": "install", "get": "install", "test": "test"],
                pairs: ["mod download": "fetch", "mod tidy": "fetch", "mod vendor": "install"]),
        Pattern(toolID: "gradle", ecosystem: .jvm, names: ["gradle", "gradlew", "org.gradle.wrapper.GradleWrapperMain",
                                                          "org.gradle.launcher.GradleMain", "org.gradle.launcher.daemon.bootstrap.GradleDaemon"],
                actions: [:], anyInvocation: "build"),
        Pattern(toolID: "maven", ecosystem: .jvm, names: ["mvn", "mvnw", "org.codehaus.plexus.classworlds.launcher.Launcher"],
                actions: [:], anyInvocation: "build"),
        Pattern(toolID: "gem", ecosystem: .ruby, names: ["gem"], actions: ["install": "install", "update": "update"]),
        Pattern(toolID: "bundler", ecosystem: .ruby, names: ["bundle", "bundler"], actions: ["install": "install", "update": "update", "": "install"]),
        Pattern(toolID: "composer", ecosystem: .php, names: ["composer", "composer.phar"], actions: ["install": "install", "update": "update",
                                                                                                 "require": "install"]),
        Pattern(toolID: "dotnet", ecosystem: .dotnet, names: ["dotnet"], actions: ["restore": "install", "build": "build", "publish": "build",
                                                                                  "test": "test"]),
        Pattern(toolID: "swift", ecosystem: .apple, names: ["swift", "swift-build"], actions: ["build": "build", "test": "test"],
                pairs: ["package resolve": "fetch", "package update": "update"]),
        Pattern(toolID: "xcodebuild", ecosystem: .apple, names: ["xcodebuild"], actions: [:], anyInvocation: "build"),
        Pattern(toolID: "cocoapods", ecosystem: .apple, names: ["pod"], actions: ["install": "install", "update": "update"]),
        Pattern(toolID: "brew", ecosystem: .homebrew, names: ["brew", "brew.rb"], actions: ["install": "install", "upgrade": "update",
                                                                                         "reinstall": "install", "update": "update",
                                                                                         "cleanup": "clean-up"]),
    ]

    /// Interpreters whose first non-option argument names the real tool.
    static let interpreters: Set<String> = ["node", "nodejs", "python", "python3", "ruby", "php", "java", "bun", "deno", "bash", "sh", "zsh"]

    /// A JVM build tool whose main class was cut from the argument list: the class path still names it.
    static func jvmBuildTool(names: [String], words: [String]) -> Pattern? {
        guard names.first == "java" else { return nil }
        if words.contains(where: { $0.contains("gradle-launcher") || $0.contains("gradle-wrapper") || $0.contains("GradleDaemon") }) {
            return patterns.first { $0.toolID == "gradle" }
        }
        if words.contains(where: { $0.contains("plexus-classworlds") }) {
            return patterns.first { $0.toolID == "maven" }
        }
        return nil
    }

    /// Installs and builds running now.
    public static func detect(_ processes: [ProcessEntry]) -> [RunningJob] {
        processes.compactMap(detect)
    }

    /// The job one process is running, or nil.
    public static func detect(_ process: ProcessEntry) -> RunningJob? {
        var words = process.arguments
        if words.isEmpty, let exe = process.executablePath { words = [exe] }
        guard !words.isEmpty else { return nil }
        let names = words.map { ($0 as NSString).lastPathComponent }

        // Find where the tool's name appears: argv[0], or after an interpreter and its options.
        var toolIndex = 0
        let isTool = patterns.contains { $0.names.contains(names[0]) }
        if !isTool, interpreters.contains(names[0]) || names[0].hasPrefix("python3.") {
            var i = 1
            while i < words.count {
                let w = words[i]
                if w == "-m", i + 1 < words.count { toolIndex = i + 1; break }
                if w.hasPrefix("-") {
                    // java -cp <path> and -jar <path> take a value.
                    if ["-cp", "-classpath", "--class-path", "-jar"].contains(w) { i += 1 }
                    i += 1
                    continue
                }
                toolIndex = i
                break
            }
            // Only options were readable (a long JVM command line is cut): fall back to the class path.
            if toolIndex == 0 { toolIndex = -1 }
        }
        let toolName = toolIndex >= 0 ? names[toolIndex] : ""
        guard let pattern = patterns.first(where: { $0.names.contains(toolName) }) ?? jvmBuildTool(names: names, words: words) else {
            return nil
        }

        let rest = Array(words.dropFirst(toolIndex + 1)).filter { !$0.hasPrefix("-") }
        let action: String?
        if let fixed = pattern.anyInvocation {
            action = fixed
        } else if rest.count >= 2, let pair = pattern.pairs["\(rest[0]) \(rest[1])"] {
            action = pair
        } else if let first = rest.first {
            action = pattern.actions[first]
        } else {
            action = pattern.actions[""]
        }
        guard let action else { return nil }
        return RunningJob(pid: process.pid, toolID: pattern.toolID, ecosystem: pattern.ecosystem, action: action,
                          commandLine: words.joined(separator: " "), workingDirectory: process.workingDirectory,
                          startedAt: process.startedAt)
    }
}
