import Foundation
import Testing
import SightglassHistory
import SightglassInsights
@testable import SightglassEngine
@testable import SightglassUI

/// The second visual review of the window areas.
@MainActor
struct AreasReview2Tests {
    @Test func totalRowCarriesTheGPUFigure() {
        #expect(AppsTable.totalKind(processes: 640, gpu: .measured(0.18)) == "640 processes · GPU 18%")
        #expect(AppsTable.totalKind(processes: 640, gpu: .unavailable("No GPU")) == "640 processes")
    }

    @Test func demoOwnersHaveNetworkAndRealBundles() {
        let rows = AppsTable.rows(DemoOwners.attribution, sort: .cpu, filter: "")
        #expect(rows.count == DemoOwners.owners.count)
        #expect(rows.filter { $0.network.text != "—" }.count == rows.count, "every demo owner has a network figure")
        let apps = DemoOwners.owners.filter { $0.owner.id.kind == .app }
        #expect(apps.allSatisfy { $0.owner.bundlePath?.hasSuffix(".app") == true }, "apps point at bundles so their icons resolve")
        #expect(!DemoOwners.owners.contains { $0.owner.name == "Spotify" }, "the same owners as the --demo data set")
    }

    @Test func rulesWithoutDataAreGroupedLast() {
        let lacking: Set<FindingRule> = [.batteryDrain, .diskFilling]
        let groups = RuleList.groups(FindingRule.allCases) { lacking.contains($0) }
        #expect(groups.waiting == FindingRule.allCases.filter { lacking.contains($0) })
        #expect(groups.judged.count + groups.waiting.count == FindingRule.allCases.count)
        #expect(!groups.judged.contains(.batteryDrain))
    }

    @Test func quietTimeFieldRoundTripsMinutes() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        for minute in [0, 7 * 60, 22 * 60 + 30, 1_439] {
            #expect(QuietTimeField.minute(QuietTimeField.date(minute, calendar: calendar, now: now), calendar: calendar) == minute)
        }
    }

    @Test func demoHistoryCoversNinetyDays() async throws {
        let end = Date(timeIntervalSince1970: 1_796_000_000)
        let history = DemoHistory.days(90, ending: end)
        #expect(history.end == end)
        let old = DateInterval(start: end.addingTimeInterval(-89 * 86_400), end: end.addingTimeInterval(-80 * 86_400))
        #expect(try await history.hasHistory(in: old))
        let stacked = try await history.stackedOwners(.cpuTime, in: DateInterval(start: end.addingTimeInterval(-90 * 86_400), end: end),
                                                      step: TimelineRange.quarter.step, top: 5)
        #expect(!stacked.owners.isEmpty, "the 90-day timeline has owners to stack")
    }
}
