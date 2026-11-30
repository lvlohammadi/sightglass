import Foundation
import Testing
@testable import SightglassAI
@testable import SightglassCLI
import SightglassEngine
@testable import SightglassInsights
@testable import SightglassNetwork

/// Every command prints its own help, and no help prints the home folder.
@Suite struct HelpTextTests {
    @Test(arguments: [Arguments.Command.vitals, .top, .ports])
    func coreCommandsPrintTheirOwnHelp(command: Arguments.Command) throws {
        let parsed = try Arguments.parse([command.rawValue, "--help"])
        #expect(parsed.command == .help)
        #expect(parsed.helpFor == command)
        let text = Arguments.usage(for: command)
        #expect(text.hasPrefix("Usage: sightglass \(command.rawValue) [options]"))
        #expect(!text.contains("Commands:"))
        #expect(text.contains("--worktrees") == (command == .top))
        #expect(text.contains("--sample") == (command != .ports))
    }

    @Test func bareHelpIsTheToolsHelp() throws {
        #expect(try Arguments.parse(["--help"]).helpFor == nil)
    }

    @Test func netSubcommandsPrintTheirOwnHelp() {
        #expect(NetworkCLI.help(for: ["--help"]) == NetworkCLI.usage)
        let quality = NetworkCLI.help(for: ["quality", "--help"])
        #expect(quality.hasPrefix("Usage: sightglass net quality [options]"))
        #expect(quality.contains("Latency, jitter and loss"))
        #expect(quality.contains("--rounds <n>           Probe rounds (default 10)\n"))
        #expect(quality.contains("Seconds between rounds (default 1; the app uses 5)"))
        #expect(!quality.contains("--interface"))
        #expect(!quality.contains("net apps"))
        let apps = NetworkCLI.help(for: ["apps", "-h"])
        #expect(!apps.contains("--target") && !apps.contains("--rounds"))
        #expect(!NetworkCLI.help(for: ["verify", "--help"]).contains("Probe rounds"))
    }

    @Test func aiSubcommandsPrintTheirOwnHelp() {
        let usage = AICLI.help(for: ["usage", "--help"])
        #expect(usage.hasPrefix("Usage: sightglass ai usage [options]"))
        #expect(usage.contains("--time-zone"))
        #expect(!usage.contains("--provider") && !usage.contains("--speed-test") && !usage.contains("--online"))
        #expect(AICLI.help(for: ["status", "--help"]).contains("--provider"))
    }

    @Test func whyAndAlertsPrintTheirOwnHelp() {
        let why = InsightsCLI.help(for: "why")
        #expect(why.hasPrefix("Usage: sightglass why [slow|hot|battery|disk]"))
        #expect(!why.contains("--lookback") && !why.contains("--rules") && !why.contains("sightglass alerts"))
        let alerts = InsightsCLI.help(for: "alerts")
        #expect(alerts.contains("--days <n>       Days to replay"))
        #expect(!alerts.contains("--folder <path>"))
    }

    @Test func noHelpPrintsTheHomeFolder() {
        let home = NSHomeDirectory()
        for text in [Arguments.usage, NetworkCLI.usage, AICLI.help, InsightsCLI.help, InsightsCLI.help(for: "insights")] {
            #expect(!text.contains(home + "/"))
        }
        #expect(InsightsCLI.help.contains("~/Library/Application Support/Sightglass/history.sqlite"))
    }

    @Test func tildeReplacesOnlyTheHomeFolder() {
        #expect(CLIUsage.tilde(NSHomeDirectory() + "/x") == "~/x")
        #expect(CLIUsage.tilde("/opt/x") == "/opt/x")
    }
}
