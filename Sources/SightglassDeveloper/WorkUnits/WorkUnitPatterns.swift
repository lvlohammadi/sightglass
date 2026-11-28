import Foundation

/// How a matching process becomes a unit.
public enum WorkUnitMode: Sendable {
    /// The unit lasts as long as the matching process; it and everything it starts are the unit.
    case process
    /// The matching process is a long-lived service (Xcode's build service). A unit opens when
    /// it starts one of `tools` and closes once it has had no child for `idleSeconds`.
    case burst(tools: Set<String>, idleSeconds: TimeInterval)
    /// The unit lasts as long as the matching app; processes that `associate` accepts are added
    /// while it runs even though the app did not start them (the simulator's devices).
    case session(associate: @Sendable (ProcessIdentity) -> Bool)
}

/// One row of the table that decides what is a unit of work.
public struct WorkUnitPattern: Sendable {
    /// What a match is.
    public let kind: WorkUnitKind
    /// Human name for the unit, such as "swift build".
    public let label: String
    /// False for heuristics: generic names (`make`, bare `yarn`) and inferred boundaries.
    public let certain: Bool
    /// How the unit's start and end are decided.
    public let mode: WorkUnitMode
    /// Decides on the parsed command, and the identity for path-based rows.
    public let matches: @Sendable (ParsedCommand, ProcessIdentity) -> Bool

    /// A row.
    public init(_ kind: WorkUnitKind, _ label: String, certain: Bool = true, mode: WorkUnitMode = .process,
                matches: @escaping @Sendable (ParsedCommand, ProcessIdentity) -> Bool) {
        self.kind = kind; self.label = label; self.certain = certain; self.mode = mode; self.matches = matches
    }
}

/// The one table of work-unit patterns. First match wins, so specific rows come before
/// general ones. Coding-agent sessions are not in this table: they come from the engine's
/// `OwnerClassifier`, the same signatures that give every process its owner.
public enum WorkUnitPatterns {
    /// Tools an IDE build service runs while building.
    public static let compilerTools: Set<String> = [
        "clang", "clang++", "swift-frontend", "swift-driver", "swiftc", "ld", "ld-classic", "libtool", "lipo",
        "actool", "ibtool", "ibtoold", "momc", "mapc", "codesign", "dsymutil", "strip", "swift-autolink-extract",
        "clang-stat-cache", "metal", "metallib", "xcstringstool", "swift-stdlib-tool", "swift-plugin-server",
    ]

    /// Every row.
    public static let all: [WorkUnitPattern] = {
        typealias P = WorkUnitPattern
        func tool(_ names: Set<String>) -> @Sendable (ParsedCommand, ProcessIdentity) -> Bool {
            { c, _ in names.contains(c.tool) }
        }
        return [
            // Xcode.
            P(.test, "xcodebuild test") { c, _ in
                c.tool == "xcodebuild" && c.words.contains { ["test", "test-without-building"].contains($0) }
            },
            P(.install, "xcodebuild resolve packages") { c, _ in
                c.tool == "xcodebuild" && c.rest.contains("-resolvePackageDependencies")
            },
            P(.build, "xcodebuild") { c, _ in
                // `xcodebuild -find make` and `-version` are lookups, not builds.
                c.tool == "xcodebuild" && !c.rest.contains { ["-find", "-version", "-showsdks", "-list", "-showBuildSettings", "-help"].contains($0) }
            },
            P(.build, "Xcode build", certain: false, mode: .burst(tools: compilerTools, idleSeconds: 3)) { c, p in
                ["SWBBuildService", "XCBBuildService"].contains(c.tool)
                    || (p.executablePath ?? "").hasSuffix("BuildService.bundle/Contents/MacOS/" + c.tool)
            },
            P(.simulator, "Simulator", certain: false, mode: .session(associate: { p in
                let path = p.executablePath ?? ""
                return p.name == "launchd_sim" || path.contains("/CoreSimulator/Devices/") || path.contains("/Library/Developer/CoreSimulator/")
            })) { _, p in
                (p.executablePath ?? "").hasSuffix("/Simulator.app/Contents/MacOS/Simulator")
            },

            // Swift and other compiled languages.
            P(.test, "swift test") { c, _ in c.tool == "swift" && c.first(["test"]) },
            P(.install, "swift package resolve") { c, _ in c.tool == "swift" && c.words("package", ["resolve", "update"]) },
            P(.build, "swift build") { c, _ in (c.tool == "swift" && c.first(["build"])) || c.tool == "swift-build" },
            P(.test, "cargo test") { c, _ in c.tool == "cargo" && c.first(["test", "t", "nextest", "bench"]) },
            P(.install, "cargo install") { c, _ in c.tool == "cargo" && c.first(["install", "fetch"]) },
            P(.build, "cargo build") { c, _ in c.tool == "cargo" && c.first(["build", "b", "check", "c", "clippy", "doc"]) },
            P(.test, "go test") { c, _ in c.tool == "go" && c.first(["test", "vet"]) },
            P(.install, "go mod download") { c, _ in c.tool == "go" && (c.words("mod", ["download", "tidy"]) || c.first(["get", "install"])) },
            P(.build, "go build") { c, _ in c.tool == "go" && c.first(["build", "generate"]) },
            P(.test, "gradle test") { c, _ in ["gradle", "gradlew"].contains(c.tool) && c.words.contains { $0 == "test" || $0 == "check" } },
            P(.build, "gradle build") { c, _ in ["gradle", "gradlew"].contains(c.tool) && c.words.contains { ["build", "assemble", "assembleDebug", "assembleRelease", "bundle"].contains($0) } },
            P(.test, "mvn test") { c, _ in c.tool == "mvn" && c.words.contains("test") },
            P(.build, "mvn package") { c, _ in c.tool == "mvn" && c.words.contains { ["package", "install", "compile", "verify"].contains($0) } },
            P(.test, "bazel test") { c, _ in ["bazel", "bazelisk"].contains(c.tool) && c.first(["test"]) },
            P(.build, "bazel build") { c, _ in ["bazel", "bazelisk"].contains(c.tool) && c.first(["build"]) },
            P(.test, "ctest", matches: tool(["ctest"])),
            P(.build, "cmake --build") { c, _ in c.tool == "cmake" && c.rest.contains("--build") },
            P(.build, "ninja", certain: false, matches: tool(["ninja"])),
            P(.build, "make", certain: false) { c, _ in ["make", "gmake"].contains(c.tool) && !c.rest.contains("-v") && !c.rest.contains("--version") },

            // JavaScript and TypeScript.
            P(.test, "npm test") { c, _ in
                ["npm", "pnpm", "yarn", "bun"].contains(c.tool)
                    && (c.first(["test", "t", "tst"]) || c.words("run", ["test", "test:unit", "test:e2e", "e2e"]))
            },
            P(.install, "npm install") { c, _ in
                ["npm", "pnpm", "bun"].contains(c.tool) && c.first(["install", "i", "ci", "add", "update", "upgrade"])
            },
            P(.install, "yarn install") { c, _ in c.tool == "yarn" && c.first(["install", "add", "upgrade"]) },
            P(.install, "yarn", certain: false) { c, _ in c.tool == "yarn" && c.words.isEmpty },
            P(.build, "npm run build") { c, _ in
                ["npm", "pnpm", "yarn", "bun"].contains(c.tool)
                    && (c.words("run", ["build", "compile", "typecheck"]) || c.first(["build"]))
            },
            P(.test, "vitest run") { c, _ in c.tool == "vitest" && c.first(["run"]) },
            P(.test, "vitest", certain: false) { c, _ in c.tool == "vitest" && c.words.isEmpty },
            P(.test, "jest", matches: tool(["jest", "mocha", "ava", "playwright", "cypress"])),
            P(.build, "tsc") { c, _ in c.tool == "tsc" && !c.rest.contains("--watch") && !c.rest.contains("-w") },
            P(.build, "vite build") { c, _ in c.tool == "vite" && c.first(["build"]) },
            P(.build, "next build") { c, _ in ["next", "nuxt", "astro", "remix", "svelte-kit"].contains(c.tool) && c.first(["build"]) },
            P(.build, "webpack", certain: false) { c, _ in ["webpack", "rollup", "esbuild", "parcel", "turbo"].contains(c.tool) && !c.rest.contains("--watch") && !c.rest.contains("serve") },

            // Python, Ruby and others.
            P(.test, "pytest", matches: tool(["pytest", "py.test"])),
            P(.test, "python unittest") { c, _ in c.tool == "unittest" || c.tool == "tox" || c.tool == "nox" },
            P(.install, "pip install") { c, _ in ["pip", "pip3"].contains(c.tool) && c.first(["install", "download"]) },
            P(.install, "uv sync") { c, _ in c.tool == "uv" && (c.first(["sync", "add", "lock"]) || c.words("pip", ["install", "sync"])) },
            P(.install, "poetry install") { c, _ in c.tool == "poetry" && c.first(["install", "add", "update", "lock"]) },
            P(.test, "rspec", matches: tool(["rspec"])),
            P(.install, "bundle install") { c, _ in c.tool == "bundle" && c.first(["install", "update"]) },
            P(.install, "gem install") { c, _ in c.tool == "gem" && c.first(["install", "update"]) },
            P(.install, "pod install") { c, _ in c.tool == "pod" && c.first(["install", "update"]) },
            P(.install, "composer install") { c, _ in c.tool == "composer" && c.first(["install", "update", "require"]) },
            P(.install, "brew install") { c, _ in c.tool == "brew" && c.first(["install", "upgrade", "reinstall", "bundle"]) },

            // Containers and models.
            P(.pull, "docker pull") { c, _ in
                ["docker", "podman", "nerdctl"].contains(c.tool)
                    && (c.first(["pull"]) || c.words("image", ["pull"]) || (c.first(["compose"]) && c.words.contains("pull")))
            },
            P(.build, "docker build") { c, _ in
                ["docker", "podman", "nerdctl"].contains(c.tool)
                    && (c.first(["build"]) || c.words("buildx", ["build", "bake"]) || c.words("image", ["build"])
                        || (c.first(["compose"]) && c.words.contains("build")))
            },
            P(.pull, "ollama pull") { c, _ in c.tool == "ollama" && c.first(["pull"]) },
        ]
    }()

    /// The first row that matches.
    public static func match(_ identity: ProcessIdentity, in patterns: [WorkUnitPattern] = all) -> (WorkUnitPattern, ParsedCommand)? {
        let command = ParsedCommand(arguments: identity.arguments, executablePath: identity.executablePath, name: identity.name)
        guard let row = patterns.first(where: { $0.matches(command, identity) }) else { return nil }
        return (row, command)
    }
}
