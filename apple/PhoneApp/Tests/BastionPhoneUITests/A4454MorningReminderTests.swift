import SwiftUI
import Testing
#if os(macOS)
import AppKit
#endif
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private final class A4454Schedule: PhoneMorningSchedule {
    let center: A710Center
    var requests = PhoneMorningRequests()
    var additions = 0
    var removals = 0
    var refuse = false
    var discard = false
    var keep = false
    var hold = false
    var waiting: CheckedContinuation<Void, Never>?

    init(_ center: A710Center) { self.center = center }

    func permission() async -> PhoneNotificationPermission { await center.permission() }
    func morningRequests() async -> PhoneMorningRequests { requests }
    func addMorning() async throws {
        additions += 1
        if hold { await withCheckedContinuation { waiting = $0 } }
        if refuse { throw PhoneTestFailure("Request declined") }
        if !discard { requests.pending = true }
    }
    func removeMorning() {
        removals += 1
        if !keep { requests = PhoneMorningRequests() }
    }
}

@MainActor private func settled(_ reminder: PhoneMorningReminder) async {
    await phoneEventually("Local calendar readback") { !reminder.busy }
}

@MainActor @Test func a4454_localTimeDefaultOffAndRelaunchWithoutContactingTheMac() async throws {
    let setup = try await A710Setup.make(start: false)
    defer { Task { await setup.end() } }
    let schedule = A4454Schedule(setup.center)
    let reminder = setup.notifier.morning
    #expect(PhoneMorningNotice.time == DateComponents(hour: Limits.morningBriefHour, minute: 0))
    #expect(PhoneMorningNotice.time.timeZone == nil && PhoneMorningNotice.time.calendar == nil)
    #expect(PhoneMorningNotice.title == "Bastion" && PhoneMorningNotice.body == "Check Home for updates.")
    reminder.connect(schedule, hosts: setup.model.hosts)
    await settled(reminder)
    #expect(!reminder.enabled && reminder.canChange)
    #expect(schedule.additions == 0 && schedule.removals == 0)
    reminder.set(true)
    #expect(!reminder.enabled && reminder.busy)
    await settled(reminder)
    #expect(reminder.enabled && reminder.canPresent)
    let relaunched = PhoneMorningReminder()
    relaunched.connect(schedule, hosts: setup.model.hosts)
    await settled(relaunched)
    #expect(relaunched.enabled && schedule.additions == 1)
    schedule.requests.delivered = true
    relaunched.set(false)
    await settled(relaunched)
    #expect(!relaunched.enabled && schedule.requests == PhoneMorningRequests())
    #expect(schedule.removals == 1)
    #expect(await setup.host.commands.isEmpty)
    #expect(setup.center.asks == 0 && setup.center.posted.isEmpty)
}

@MainActor @Test func a4454_permissionLossRemovesOnlyTheReminderAndNeverPromptsOrReinstalls() async throws {
    let setup = try await A710Setup.make(start: false)
    defer { Task { await setup.end() } }
    let schedule = A4454Schedule(setup.center)
    let reminder = setup.notifier.morning
    setup.center.state = .notAsked
    reminder.connect(schedule, hosts: setup.model.hosts)
    await settled(reminder)
    reminder.set(true)
    #expect(!reminder.canChange && reminder.explanation?.contains("Notifications") == true)
    setup.center.state = .allowed
    setup.notifier.sceneChanged(active: true)
    await settled(reminder)
    #expect(!reminder.enabled && schedule.additions == 0)
    reminder.set(true)
    await settled(reminder)
    #expect(reminder.enabled)
    schedule.requests.delivered = true
    setup.center.state = .denied
    setup.notifier.sceneChanged(active: true)
    await settled(reminder)
    #expect(!reminder.canChange && !reminder.enabled && schedule.requests == PhoneMorningRequests())
    setup.center.state = .allowed
    setup.notifier.sceneChanged(active: true)
    await settled(reminder)
    #expect(reminder.canChange && !reminder.enabled)
    #expect(schedule.additions == 1 && schedule.removals == 1 && setup.center.asks == 0)
}

@MainActor @Test func a4454_requestFailuresDoNotInventASavedState() async throws {
    let setup = try await A710Setup.make(start: false)
    defer { Task { await setup.end() } }
    let schedule = A4454Schedule(setup.center)
    let reminder = setup.notifier.morning
    reminder.connect(schedule, hosts: setup.model.hosts)
    await settled(reminder)
    schedule.refuse = true
    reminder.set(true)
    await settled(reminder)
    #expect(!reminder.enabled && reminder.problem != nil)
    schedule.refuse = false
    schedule.discard = true
    reminder.set(true)
    await settled(reminder)
    #expect(!reminder.enabled && reminder.problem != nil)
    schedule.discard = false
    reminder.set(true)
    await settled(reminder)
    #expect(reminder.enabled && reminder.problem == nil)
    schedule.keep = true
    reminder.set(false)
    await settled(reminder)
    #expect(reminder.enabled && reminder.problem != nil && !reminder.canPresent)
    schedule.keep = false
    reminder.refresh()
    await settled(reminder)
    #expect(!reminder.enabled && schedule.removals == 2 && reminder.problem == nil)
    schedule.requests = PhoneMorningRequests(pending: true, unexpected: true)
    reminder.refresh()
    await settled(reminder)
    #expect(!reminder.enabled && reminder.problem != nil && schedule.requests == PhoneMorningRequests())
}

@MainActor @Test func a4454_delayedAdditionCannotUndoOptOutOrLossOfTheLastPairing() async throws {
    let setup = try await A710Setup.make(start: false)
    defer { Task { await setup.end() } }
    let schedule = A4454Schedule(setup.center)
    let reminder = setup.notifier.morning
    reminder.connect(schedule, hosts: setup.model.hosts)
    await settled(reminder)
    schedule.hold = true
    for unpaired in [false, true] {
        reminder.set(true)
        await phoneEventually("An add is waiting") { schedule.waiting != nil }
        #expect(!reminder.enabled && !reminder.canPresent)
        if unpaired { reminder.follow([]) } else { reminder.set(false) }
        reminder.refresh()
        schedule.waiting?.resume()
        schedule.waiting = nil
        await settled(reminder)
        #expect(!reminder.enabled && schedule.requests == PhoneMorningRequests() && reminder.problem == nil)
    }
    #expect(!reminder.canChange && schedule.additions == 2 && schedule.removals == 2)
    var host = try #require(setup.model.hosts.first)
    reminder.follow([host, host])
    await settled(reminder)
    #expect(!reminder.canChange)
    host.state = .rejected(.revoked)
    reminder.follow([host])
    await settled(reminder)
    #expect(!reminder.canChange)
    reminder.follow(setup.model.hosts)
    await settled(reminder)
    #expect(reminder.canChange && !reminder.enabled && schedule.additions == 2)
}

@MainActor @Test func a4454_oneVerifiedOfflinePairingIsEnoughUntilTheLastOneGoes() async throws {
    let setup = try await A710Setup.make(start: false)
    defer { Task { await setup.end() } }
    let schedule = A4454Schedule(setup.center)
    let reminder = setup.notifier.morning
    let first = try #require(setup.model.hosts.first)
    var other = first
    other.record.id = BastionID.make()
    other.record.firstHostID = BastionID.make()
    other.record.deviceID = BastionID.make()
    other.row = .unreachable
    schedule.requests = PhoneMorningRequests(pending: true, delivered: true)
    reminder.connect(schedule, hosts: [first, other])
    await settled(reminder)
    reminder.follow([other])
    await settled(reminder)
    #expect(reminder.enabled && schedule.removals == 0)
    other.record.hostKey = nil
    reminder.follow([other])
    await settled(reminder)
    #expect(!reminder.canChange && !reminder.enabled && schedule.requests == PhoneMorningRequests())
    #expect(schedule.additions == 0 && schedule.removals == 1)
}

@MainActor @Test func a4454_onlyTheCurrentLocalTapCancelsImplicitChatRestoration() async throws {
    let setup = try await A710Setup.make(start: false)
    defer { Task { await setup.end() } }
    let schedule = A4454Schedule(setup.center)
    let reminder = setup.notifier.morning
    schedule.requests.pending = true
    reminder.connect(schedule, hosts: setup.model.hosts)
    await settled(reminder)
    var opening = PhoneOpening()
    opening.begin(home: false, saved: setup.record.id + "\nws-1", hosts: setup.model.hosts)
    #expect(PhoneMorningNotice.local(PhoneMorningNotice.id, isPush: false))
    #expect(!PhoneMorningNotice.local(PhoneMorningNotice.id, isPush: true))
    #expect(!PhoneMorningNotice.local("chat:needsYou", isPush: false))
    reminder.tapped(isTap: false, matches: true)
    reminder.tapped(isTap: true, matches: false)
    reminder.takeHome(&opening)
    #expect(opening.pending && !reminder.checkingTap)
    schedule.requests.pending = false
    reminder.tapped(isTap: true, matches: true)
    await settled(reminder)
    reminder.takeHome(&opening)
    #expect(opening.pending && !reminder.enabled)
    schedule.requests.pending = true
    reminder.tapped(isTap: true, matches: true)
    #expect(reminder.checkingTap)
    await settled(reminder)
    #expect(reminder.openHome)
    reminder.takeHome(&opening)
    #expect(!opening.pending && !reminder.openHome)
    #expect(setup.notifier.opening == nil && setup.model.chat == nil)
    #expect(await setup.host.commands.isEmpty)
}

#if os(macOS)
@MainActor @Test func a4454_settingsUsesOnePhoneWideConfirmedSwitchAndMakesNoRequestOnVisit() async throws {
    let setup = try await A710Setup.make(start: false)
    defer { Task { await setup.end() } }
    let schedule = A4454Schedule(setup.center)
    let reminder = setup.notifier.morning
    reminder.connect(schedule, hosts: setup.model.hosts)
    await settled(reminder)
    let settings = PhoneSettingsSheet(
        machines: [], actions: .none, usageSource: { _ in nil }, limitsSource: { _ in nil },
        morning: reminder, terminalVisible: { true }) { EmptyView() }
        .frame(width: 320)
    let (window, view) = PhoneSnapshot.laidOutView(of: settings, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func controls() -> [A3012Node] {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).filter { $0.id == "settings.morning" }
    }
    #expect(controls().count == 1)
    let toggle = try #require(controls().first)
    #expect(toggle.object.isAccessibilityEnabled?() == true)
    #expect(schedule.additions == 0 && setup.center.asks == 0)
    _ = toggle.press()
    await phoneEventually("The switch requested a single reminder") { reminder.enabled }
    #expect(schedule.additions == 1)
    setup.center.state = .denied
    setup.notifier.sceneChanged(active: true)
    await phoneEventually("The switch is off and disabled") {
        !reminder.busy && !reminder.enabled && controls().first?.object.isAccessibilityEnabled?() == false
    }
    _ = toggle.press()
    await settled(reminder)
    #expect(schedule.additions == 1 && schedule.removals == 1 && setup.center.asks == 0)
}
#endif
