import Foundation

/// How to recognise one kind of dependency or build-output folder, and what rebuilds it.
public struct DependencyRule: Sendable {
    /// A file that ties a folder to a tool.
    public struct Source: Sendable {
        /// File name next to the project.
        public var name: String
        /// The tool that reads it.
        public var toolID: String?
        /// What a person would run to rebuild from it.
        public var hint: String?

        init(_ name: String, _ toolID: String?, _ hint: String? = nil) {
            self.name = name
            self.toolID = toolID
            self.hint = hint
        }
    }

    /// Folder name to match.
    public var folderName: String
    /// The kind recorded when the rule matches.
    public var kind: DependencyKind
    /// The folder counts only when one of these files sits in the project folder. Empty: always counts.
    public var requiredSiblings: [String]
    /// The folder counts only when one of these entries exists inside it. Empty: no check.
    public var requiredInside: [String]
    /// Lockfiles, most specific first.
    public var lockfiles: [Source]
    /// Manifests, most specific first.
    public var manifests: [Source]
    /// Look for the lockfile in parent folders too (workspaces keep one lockfile at the top).
    public var searchParents: Bool
    /// The project folder is this many levels above the folder (2 for `vendor/bundle`).
    public var projectDepth: Int
    /// The folder's parent must have this name (for `vendor/bundle`).
    public var parentName: String?
}

/// The rules Sightglass applies, in order; the first rule whose conditions hold wins.
public enum DependencyRules {
    private typealias S = DependencyRule.Source

    /// Every rule.
    public static let all: [DependencyRule] = [
        DependencyRule(folderName: "node_modules", kind: .nodeModules, requiredSiblings: [], requiredInside: [],
                       lockfiles: [S("pnpm-lock.yaml", "pnpm", "pnpm install"), S("package-lock.json", "npm", "npm ci"),
                                   S("npm-shrinkwrap.json", "npm", "npm ci"), S("yarn.lock", "yarn", "yarn install"),
                                   S("bun.lock", "bun", "bun install"), S("bun.lockb", "bun", "bun install"),
                                   S("deno.lock", "deno", "deno install")],
                       manifests: [S("package.json", nil, "npm install")], searchParents: true, projectDepth: 1, parentName: nil),
    ] + virtualEnvRules + [
        DependencyRule(folderName: ".tox", kind: .toxEnvironments, requiredSiblings: ["tox.ini", "pyproject.toml", "setup.cfg"],
                       requiredInside: [], lockfiles: [], manifests: [S("tox.ini", "tox", "tox"), S("pyproject.toml", "tox", "tox")],
                       searchParents: false, projectDepth: 1, parentName: nil),
        DependencyRule(folderName: "target", kind: .cargoTarget, requiredSiblings: ["Cargo.toml"],
                       requiredInside: ["CACHEDIR.TAG", ".rustc_info.json", "debug", "release"],
                       lockfiles: [S("Cargo.lock", "cargo", "cargo build")], manifests: [S("Cargo.toml", "cargo", "cargo build")],
                       searchParents: false, projectDepth: 1, parentName: nil),
        DependencyRule(folderName: "target", kind: .mavenTarget, requiredSiblings: ["pom.xml"], requiredInside: [],
                       lockfiles: [], manifests: [S("pom.xml", "maven", "mvn package")], searchParents: false, projectDepth: 1, parentName: nil),
        DependencyRule(folderName: "Pods", kind: .cocoaPods, requiredSiblings: ["Podfile"], requiredInside: [],
                       lockfiles: [S("Podfile.lock", "cocoapods", "pod install")], manifests: [S("Podfile", "cocoapods", "pod install")],
                       searchParents: false, projectDepth: 1, parentName: nil),
        DependencyRule(folderName: "vendor", kind: .composerVendor, requiredSiblings: ["composer.json"], requiredInside: [],
                       lockfiles: [S("composer.lock", "composer", "composer install")],
                       manifests: [S("composer.json", "composer", "composer install")], searchParents: false, projectDepth: 1, parentName: nil),
        DependencyRule(folderName: "vendor", kind: .goVendor, requiredSiblings: ["go.mod"], requiredInside: ["modules.txt"],
                       lockfiles: [S("go.sum", "go", "go mod vendor")], manifests: [S("go.mod", "go", "go mod vendor")],
                       searchParents: false, projectDepth: 1, parentName: nil),
        DependencyRule(folderName: "bundle", kind: .bundlerVendor, requiredSiblings: ["Gemfile"], requiredInside: [],
                       lockfiles: [S("Gemfile.lock", "bundler", "bundle install")], manifests: [S("Gemfile", "bundler", "bundle install")],
                       searchParents: false, projectDepth: 2, parentName: "vendor"),
        DependencyRule(folderName: ".gradle", kind: .gradleProjectCache,
                       requiredSiblings: ["settings.gradle", "settings.gradle.kts", "build.gradle", "build.gradle.kts"], requiredInside: [],
                       lockfiles: [S("gradle.lockfile", "gradle", "gradle build")],
                       manifests: [S("settings.gradle.kts", "gradle", "gradle build"), S("settings.gradle", "gradle", "gradle build"),
                                   S("build.gradle.kts", "gradle", "gradle build"), S("build.gradle", "gradle", "gradle build")],
                       searchParents: false, projectDepth: 1, parentName: nil),
        DependencyRule(folderName: "build", kind: .gradleBuild, requiredSiblings: ["build.gradle", "build.gradle.kts"], requiredInside: [],
                       lockfiles: [], manifests: [S("build.gradle.kts", "gradle", "gradle build"), S("build.gradle", "gradle", "gradle build")],
                       searchParents: false, projectDepth: 1, parentName: nil),
        DependencyRule(folderName: ".build", kind: .swiftBuild, requiredSiblings: ["Package.swift"], requiredInside: [],
                       lockfiles: [S("Package.resolved", "swift", "swift build")], manifests: [S("Package.swift", "swift", "swift build")],
                       searchParents: false, projectDepth: 1, parentName: nil),
        buildOutput(".next", .nextBuild), buildOutput(".nuxt", .nuxtBuild), buildOutput(".svelte-kit", .svelteKitBuild),
        buildOutput(".turbo", .turboCache), buildOutput(".parcel-cache", .parcelCache),
    ]

    private static let pythonLockfiles: [S] = [
        S("uv.lock", "uv", "uv sync"), S("poetry.lock", "poetry", "poetry install"), S("Pipfile.lock", "pipenv", "pipenv install"),
        S("pdm.lock", "pdm", "pdm install"), S("requirements.lock", "rye", "rye sync"),
    ]
    private static let pythonManifests: [S] = [
        S("pyproject.toml", "pip", "pip install -e ."), S("requirements.txt", "pip", "pip install -r requirements.txt"),
        S("Pipfile", "pipenv", "pipenv install"), S("setup.py", "pip", "pip install -e ."), S("setup.cfg", "pip", "pip install -e ."),
    ]

    private static var virtualEnvRules: [DependencyRule] {
        [".venv", "venv", "env", ".env", "virtualenv"].map { name in
            DependencyRule(folderName: name, kind: .pythonVirtualEnv, requiredSiblings: [], requiredInside: ["pyvenv.cfg"],
                           lockfiles: pythonLockfiles, manifests: pythonManifests, searchParents: false, projectDepth: 1, parentName: nil)
        }
    }

    private static func buildOutput(_ name: String, _ kind: DependencyKind) -> DependencyRule {
        DependencyRule(folderName: name, kind: kind, requiredSiblings: ["package.json"], requiredInside: [],
                       lockfiles: [], manifests: [S("package.json", nil, "the project's build script")],
                       searchParents: false, projectDepth: 1, parentName: nil)
    }

    /// Folder names some rule may match; any other name is descended into without further checks.
    public static let names: Set<String> = Set(all.map(\.folderName))
}
