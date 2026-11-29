import Foundation
import Testing
@testable import SightglassUI

private func freshDefaults() -> UserDefaults {
    let name = "sightglass.test.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    defaults.removePersistentDomain(forName: name)
    return defaults
}

@Suite struct FirstRunStateTests {
    @Test func showsOnceThenNever() {
        let state = FirstRunState(defaults: freshDefaults())
        #expect(state.shouldShow)
        state.complete()
        #expect(!state.shouldShow)
        #expect(!FirstRunState(defaults: state.defaults).shouldShow)
    }
}

@MainActor @Suite struct OutboundConnectionTests {
    @Test func everythingOffExceptTheUpdateCheck() {
        let connections = OutboundConnections(defaults: freshDefaults())
        for connection in OutboundConnections.Connection.allCases {
            #expect(connections.isOn(connection) == (connection == .updateCheck))
        }
    }

    @Test func choicesAreKept() {
        let defaults = freshDefaults()
        let connections = OutboundConnections(defaults: defaults)
        connections.set(.updateCheck, false)
        connections.set(.publicAddress, true)
        let again = OutboundConnections(defaults: defaults)
        #expect(!again.isOn(.updateCheck))
        #expect(again.isOn(.publicAddress))
        #expect(!again.isOn(.providerStatus))
    }
}

/// A permission that answers like the system would, without a prompt.
@MainActor
final class FakePermission: PermissionProvider {
    var current: PermissionState
    let answer: PermissionState
    var prompts = 0
    init(_ current: PermissionState, answer: PermissionState = .granted) { self.current = current; self.answer = answer }
    func state() async -> PermissionState { current }
    func request() async -> PermissionState { prompts += 1; current = answer; return current }
}

@MainActor @Suite struct PermissionCenterTests {
    @Test func notAskedIsOfferedAndAllowShowsTheSystemPromptOnce() async {
        let fake = FakePermission(.notAsked)
        let center = PermissionCenter(providers: [.location: fake], defaults: freshDefaults())
        await center.refresh(.location)
        #expect(center.shouldOffer(.location))
        await center.allow(.location)
        #expect(center.state(.location) == .granted)
        #expect(!center.shouldOffer(.location))
        await center.allow(.location)
        #expect(fake.prompts == 1)
    }

    @Test func refusedInThePromptLeadsToSettingsNotAnotherPrompt() async {
        let fake = FakePermission(.notAsked, answer: .denied)
        let center = PermissionCenter(providers: [.notifications: fake], defaults: freshDefaults())
        await center.refresh(.notifications)
        await center.allow(.notifications)
        #expect(center.state(.notifications) == .denied)
        #expect(!center.shouldOffer(.notifications))
        await center.allow(.notifications)
        #expect(fake.prompts == 1)
    }

    @Test func notNowIsRememberedUntilTheUserAllowsFromSettings() async {
        let defaults = freshDefaults()
        let fake = FakePermission(.notAsked)
        let center = PermissionCenter(providers: [.location: fake], defaults: defaults)
        await center.refresh(.location)
        center.decline(.location)
        #expect(!center.shouldOffer(.location))
        #expect(!PermissionCenter(providers: [.location: fake], defaults: defaults).shouldOffer(.location))
        await center.allow(.location)
        #expect(!center.isDeclined(.location))
        #expect(center.state(.location) == .granted)
    }

    @Test func revokedLaterInSystemSettingsShowsAsDenied() async {
        let fake = FakePermission(.granted)
        let center = PermissionCenter(providers: [.location: fake], defaults: freshDefaults())
        await center.refresh(.location)
        #expect(center.state(.location) == .granted)
        fake.current = .denied
        await center.refresh(.location)
        #expect(center.state(.location) == .denied)
    }

    @Test func unavailableIsNeverOffered() async {
        let center = PermissionCenter(providers: [.notifications: FakePermission(.unavailable("Needs the app bundle"))],
                                      defaults: freshDefaults())
        await center.refresh(.notifications)
        #expect(!center.shouldOffer(.notifications))
        #expect(center.state(.notifications) == .unavailable("Needs the app bundle"))
    }

    @Test func systemStatesMapToTheFourStates() {
        #expect(LocationPermission.map(.notDetermined) == .notAsked)
        #expect(LocationPermission.map(.authorizedAlways) == .granted)
        #expect(LocationPermission.map(.denied) == .denied)
        #expect(NotificationPermission.map(.provisional) == .granted)
        #expect(NotificationPermission.map(.denied) == .denied)
    }
}
