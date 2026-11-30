import Foundation
import Synchronization
import Testing
@testable import SightglassUI

/// A login-item service that behaves like `SMAppService.mainApp`, in memory.
final class FakeLoginItemService: LoginItemService {
    struct Failure: LocalizedError { var errorDescription: String? { "Operation not permitted" } }
    let state: Mutex<LoginItemStatus>
    let needsApproval: Bool
    let fails: Bool
    let openedSettings = Mutex(0)

    init(_ status: LoginItemStatus = .disabled, needsApproval: Bool = false, fails: Bool = false) {
        state = Mutex(status); self.needsApproval = needsApproval; self.fails = fails
    }
    func status() -> LoginItemStatus { state.withLock { $0 } }
    func register() throws {
        if fails { throw Failure() }
        state.withLock { $0 = needsApproval ? .requiresApproval : .enabled }
    }
    func unregister() throws {
        if fails { throw Failure() }
        state.withLock { $0 = .disabled }
    }
    func openSystemSettings() { openedSettings.withLock { $0 += 1 } }
}

@MainActor @Suite struct LoginItemTests {
    @Test func offByDefaultAndShowsTheSystemsState() {
        let item = LoginItem(service: FakeLoginItemService(), inAppBundle: true)
        #expect(item.status == .disabled)
        #expect(!item.isOn)
        #expect(item.isAvailable)
    }

    @Test func turningOnAndOffFollowsTheService() {
        let item = LoginItem(service: FakeLoginItemService(), inAppBundle: true)
        item.set(true)
        #expect(item.status == .enabled && item.isOn)
        item.set(false)
        #expect(item.status == .disabled && !item.isOn)
    }

    @Test func approvalPendingCountsAsOnAndOffersSettings() {
        let service = FakeLoginItemService(needsApproval: true)
        let item = LoginItem(service: service)
        item.set(true)
        #expect(item.status == .requiresApproval)
        #expect(item.isOn)
        item.openSystemSettings()
        #expect(service.openedSettings.withLock { $0 } == 1)
    }

    @Test func aFailureKeepsTheTruthAndSaysWhy() {
        let item = LoginItem(service: FakeLoginItemService(.disabled, fails: true))
        item.set(true)
        #expect(item.status == .disabled)
        #expect(item.lastError == "Operation not permitted")
        item.set(false)
        #expect(item.lastError == "Operation not permitted")
    }

    @Test func changesMadeInSystemSettingsShowAfterRefresh() {
        let service = FakeLoginItemService(.enabled)
        let item = LoginItem(service: service)
        #expect(item.isOn)
        service.state.withLock { $0 = .disabled }
        item.refresh()
        #expect(!item.isOn)
    }

    @Test func outsideABundleTheSwitchIsUnavailable() {
        // Outside an app bundle there is nothing to register.
        let outside = LoginItem(service: FakeLoginItemService(.notFound), inAppBundle: false)
        #expect(!outside.isAvailable && !outside.isOn)
        // From a bundle, notFound is what a never-registered copy reports: the switch works.
        let fresh = FakeLoginItemService(.notFound)
        let item = LoginItem(service: fresh, inAppBundle: true)
        #expect(item.isAvailable && !item.isOn)
        item.set(true)
        #expect(item.isOn)
    }
}
