import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

#if DEBUG || targetEnvironment(simulator)
@MainActor private struct A3742Pair {
    let folder: PhoneTempFolder
    let suite: String
    let defaults: UserDefaults
    let fixture: FixturePhoneAlerts
    let model: PhoneModel
    let alerts: PhoneAlertPreferences
    let link: PhoneMachineLink.ID

    var reviews: PhoneReviewAlertPreferences { alerts.reviews }

    static func start() async throws -> Self {
        let folder = try PhoneTempFolder().make()
        let suite = "A3742." + BastionID.make()
        let defaults = try #require(UserDefaults(suiteName: suite))
        try folder.records.save([FixtureHost.record])
        let fixture = FixturePhoneAlerts()
        let world = FixtureWorld(phoneAlerts: fixture)
        let model = PhoneModel(
            records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
            colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in FixtureDialer(world: world) },
            hasTailnet: { true }, timing: phoneTestTiming, defaults: defaults)
        model.loadModelPreferences(defaults)
        let alerts = PhoneAlertPreferences(model: model)
        model.start()
        model.setActive(true, chatID: nil)
        await phoneEventually("Keyed Mac is live") { alerts.target(FixtureHost.recordID) != nil }
        let link = try #require(alerts.target(FixtureHost.recordID))
        alerts.follow()
        return Self(folder: folder, suite: suite, defaults: defaults, fixture: fixture, model: model, alerts: alerts, link: link)
    }

    func selection() async throws -> PhoneReviewAlertPreferences.Selection {
        if reviews.state(link) == .idle { reviews.refresh(link) }
        await phoneEventually("Confirmed by the same Mac") { reviews.confirmed(link) != nil }
        guard case .confirmed(let selection) = reviews.state(link) else { throw PhoneTestFailure("Missing review alert choices") }
        return selection
    }

    func end() async {
        await fixture.setReviewMode(.normal)
        await model.stop()
        defaults.removePersistentDomain(forName: suite)
        folder.remove()
    }
}

@MainActor @Test func a3742_reviewAlertOptInRequiresLiveConfirmationOnEveryVisit() async throws {
    let pair = try await A3742Pair.start()
    defer { Task { await pair.end() } }
    let link = pair.link
    let reviews = pair.reviews
    let identity = try #require(PhoneAlertPreferences.Pair(FixtureHost.record))
    #expect(await pair.fixture.reviewReads == 0)
    #expect(reviews.state(link) == .idle && reviews.confirmed(link) == nil)
    var events = 0
    reviews.changed = { [weak alerts = pair.alerts] in
        events += 1
        alerts?.follow()
    }
    let initial = try await pair.selection()
    #expect(initial.settings == BNReviewAlerts())
    #expect(events == 1)
    pair.alerts.follow()
    #expect(events == 1)
    await pair.fixture.setReviewMode(.holdRead)
    reviews.change(.readyToMerge, enabled: true, from: initial)
    reviews.change(.merged, enabled: true, from: initial)
    await phoneEventually("Wait for the readback") { await pair.fixture.reviewReads == 2 }
    #expect(reviews.state(link) == .updating(initial))
    #expect(reviews.confirmed(link) == nil && events == 2)
    #expect(pair.defaults.object(forKey: identity.reviewKey) == nil)
    await pair.fixture.setReviewMode(.normal)
    let ready = try await pair.selection()
    #expect(ready.enabled(.readyToMerge) && !ready.enabled(.merged) && events == 3)
    #expect(await pair.fixture.reviewChanges == 1)
    #expect(pair.defaults.data(forKey: identity.reviewKey) != nil)
    #expect(pair.defaults.data(forKey: identity.key) == nil)
    #expect(await pair.fixture.reads == 0)
    #expect(await pair.fixture.changes == 0)

    await pair.fixture.setReviewMode(.holdRead)
    let reopened = PhoneAlertPreferences(model: pair.model)
    reopened.follow()
    #expect(reopened.reviews.state(link) == .loading && reopened.reviews.confirmed(link) == nil)
    await phoneEventually("Check stored opt-in on this pairing") { await pair.fixture.reviewReads == 3 }
    await pair.fixture.setReviewMode(.normal)
    await phoneEventually("Live read after relaunch") { reopened.reviews.confirmed(link) == ready.settings }
    reopened.reviews.change(.readyToMerge, enabled: false, from: ready)
    #expect(reopened.reviews.confirmed(link) == ready.settings)
    reviews.change(.readyToMerge, enabled: false, from: ready)
    let off = try await pair.selection()
    #expect(!off.enabled(.readyToMerge) && !off.enabled(.merged))
    let offLaunch = PhoneAlertPreferences(model: pair.model)
    offLaunch.follow()
    #expect(offLaunch.reviews.state(link) == .idle)
    #expect(await pair.fixture.reviewReads == 4)
}

@MainActor @Test func a3742_failedOrStaleRepliesCannotChangeAgentPreferencesOrEnableDelivery() async throws {
    let pair = try await A3742Pair.start()
    defer { Task { await pair.end() } }
    let reviews = pair.reviews
    let initial = try await pair.selection()
    var external = BNChangeReviewAlerts()
    external.readyToMerge = true
    external.merged = false
    #expect(await pair.fixture.changeReview(external))
    reviews.change(.merged, enabled: true, from: initial)
    await phoneEventually("Stale revision needs explicit refresh") { reviews.state(pair.link) == .uncertain }
    #expect(reviews.confirmed(pair.link) == nil)
    await pair.fixture.setReviewMode(.unsupported)
    reviews.refresh(pair.link)
    await phoneEventually("Older Mac") { reviews.state(pair.link) == .unavailable }
    #expect(reviews.confirmed(pair.link) == nil)
    await pair.fixture.setReviewMode(.normal)
    reviews.refresh(pair.link)
    let current = try await pair.selection()
    #expect(current.enabled(.readyToMerge) && !current.enabled(.merged))
    await pair.fixture.setReviewMode(.reusedRevision)
    reviews.change(.merged, enabled: true, from: current)
    await phoneEventually("A reused revision never confirms a change") { reviews.state(pair.link) == .uncertain }
    #expect(reviews.confirmed(pair.link) == nil)
    reviews.refresh(pair.link)
    await phoneEventually("Same revision cannot stand for different flags") { reviews.state(pair.link) == .uncertain }
    #expect(await pair.fixture.reviewChanges == 3)
    #expect(await pair.fixture.settings == BNPhoneAlerts())
}

@MainActor @Test func a3742_lostReceiptCannotReplayAndAReplacementDiscardsTheOldRead() async throws {
    let pair = try await A3742Pair.start()
    defer { Task { await pair.end() } }
    let reviews = pair.reviews
    let initial = try await pair.selection()
    reviews.change(.merged, enabled: true, from: initial)
    let enabled = try await pair.selection()
    await pair.fixture.setReviewMode(.loseReceipt)
    reviews.change(.readyToMerge, enabled: true, from: enabled)
    await phoneEventually("Original connection replaced") {
        guard let next = pair.alerts.target(FixtureHost.recordID) else { return false }
        return next.commandGeneration != pair.link.commandGeneration
    }
    let next = try #require(pair.alerts.target(FixtureHost.recordID))
    #expect(reviews.confirmed(pair.link) == nil && reviews.confirmed(next) == nil)
    await pair.fixture.setReviewMode(.holdRead)
    pair.alerts.follow()
    await phoneEventually("Opted in before the lost reply, recheck with a read only") { await pair.fixture.reviewReads == 3 }
    #expect(reviews.state(next) == .loading)
    pair.model.modelListsConnection[FixtureHost.recordID, default: 0] += 1
    await pair.fixture.setReviewMode(.normal)
    reviews.change(.merged, enabled: false, from: enabled)
    #expect(reviews.confirmed(next) == nil)
    pair.alerts.follow()
    let fresh = try #require(pair.alerts.target(FixtureHost.recordID))
    await phoneEventually("Independent live confirmation") { reviews.confirmed(fresh)?.readyToMerge == true }
    #expect(reviews.confirmed(fresh)?.merged == true)
    #expect(await pair.fixture.reviewChanges == 2)
    var duplicate = FixtureHost.record
    duplicate.id = BastionID.make()
    pair.model.add(duplicate)
    pair.alerts.follow()
    #expect(pair.alerts.target(FixtureHost.recordID) == nil)
    #expect(reviews.confirmed(fresh) == nil)
}

#if os(macOS)
import AppKit

@MainActor @Test func a3742_reviewSwitchesAreInactiveUntilTheCorrectVisiblePairingIsConfirmed() async throws {
    let pair = try await A3742Pair.start()
    defer { Task { await pair.end() } }
    let machines = PhoneRoot.workspacesValues(hosts: pair.model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let mac = try #require(machines.first)
    var other = mac
    other.recordID = "another"
    #expect(!pair.reviews.matches(other, link: pair.link))
    let target = PhoneAlertSettings.Target(mac, preferences: pair.alerts)
    let sheet = PhoneAlertSettings(target: target, preferences: pair.alerts, visible: { true })
    let (hidden, inactive) = PhoneSnapshot.laidOutView(of: sheet.environment(\.scenePhase, .inactive), dynamicTypeSize: .large)
    defer { hidden.orderOut(nil) }
    #expect(!a3012Nodes(inactive).contains { $0.id == "alerts.reviews.readyToMerge" })
    #expect(await pair.fixture.reviewReads == 0)
    let (window, view) = PhoneSnapshot.laidOutView(of: sheet.environment(\.scenePhase, .active), dynamicTypeSize: .large)
    defer { window.orderOut(nil) }
    func option(_ id: String) -> A3012Node? {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).first { $0.id == "alerts.reviews." + id }
    }
    await phoneEventually("Two review choices on the active Mac") { option("readyToMerge") != nil && option("merged") != nil }
    let ready = try #require(option("readyToMerge"))
    await pair.fixture.setReviewMode(.holdRead)
    _ = ready.press()
    await phoneEventually("Wait for the new revision") { option("saving") != nil }
    let merged = try #require(option("merged"))
    #expect(merged.object.isAccessibilityEnabled?() == false)
    await pair.fixture.setReviewMode(.normal)
    await phoneEventually("Confirmed switch") { pair.reviews.confirmed(pair.link)?.readyToMerge == true }
    let stale = try #require(option("merged"))
    pair.model.modelListsConnection[FixtureHost.recordID, default: 0] += 1
    _ = stale.press()
    #expect(await pair.fixture.reviewChanges == 1)
    #expect(pair.reviews.confirmed(pair.link) == nil)
}
#endif
#endif
