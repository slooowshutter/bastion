import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3890Drawer(_ model: PhoneModel, pins: PhonePins) -> PhoneDrawerValues {
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date())
    var values = PhoneDrawerValues(rows: rows, groupHosts: PhoneDrawerGroups.live(model))
    pins.display(in: &values, model: model)
    return values
}

private extension PhoneTestHost {
    var a3890Pins: [BNSetWorkspacePin] {
        commands.compactMap { if case .setWorkspacePin(let request) = $0 { request } else { nil } }
    }
}

@MainActor @Test(arguments: [true, false])
func a3890_legacyPinsStayLocalUntilAnExplicitDecision(_ shared: Bool) async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let suite = BastionID.make()
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let pins = PhonePins(defaults: defaults)
    var snapshot = phoneSnapshot(workspace: shared ? BastionID.make() : "ws-legacy")
    snapshot.projects[0].kind = .git
    snapshot.supportsWorkspacePins = shared
    snapshot.workspaces[0].createdMs = shared ? 100 : 0
    let id = snapshot.workspaces[0].workspaceID
    let old = PhoneStageChip.key(recordID: setup.record.id, workspaceID: id)
    let other = PhoneStageChip.key(recordID: BastionID.make(), workspaceID: id)
    pins.toggle(old)
    pins.toggle(other)
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("workspace is synced") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    let before = a3890Drawer(model, pins: pins)
    let row = try #require(before.rows.first)
    let source = try #require(before.groupHosts.first)
    let target = try #require(before.pinTargets[old])
    let watches = await setup.host.subscribes
    pins.reconcile(before.pinTargets, model: model)
    #expect(target.shared == shared)
    #expect(before.pinned.contains(row.id) && pins.ids == [old, other])
    #expect(await setup.host.a3890Pins.isEmpty)

    await pins.change(false, row: row, source: source, target: target, model: model)
    if shared {
        // The generic test host replies with Done. It cannot confirm this change.
        let sent = await setup.host.a3890Pins
        #expect(sent.count == 1 && sent.first?.workspaceID == id)
        #expect(sent.first?.createdMs == 100 && sent.first?.expectedChangedMs == 0 && sent.first?.pinned == false)
        #expect(pins.failure != nil && pins.ids.contains(old))
        #expect(a3890Drawer(model, pins: pins).pinned.contains(old))
        var unpinned = snapshot.workspaces[0]
        unpinned.pin.changedMs = 101
        unpinned.pin.pinned = false
        try await setup.host.pushHostEvent(.with { $0.workspaceUpserted = unpinned })
        await phoneEventually("host unpin") { model.hosts.first?.work.workspaces.first == unpinned }
        let now = a3890Drawer(model, pins: pins)
        #expect(!now.pinned.contains(old) && pins.ids.contains(old))
        pins.reconcile(now.pinTargets, model: model)
        #expect(PhonePins(defaults: defaults).ids == [other])
        await pins.change(false, row: row, source: source, target: target, model: model)
        #expect(await setup.host.a3890Pins == sent)
        await pins.change(true, row: row, source: source, target: now.pinTargets[old], model: model)
        let next = await setup.host.a3890Pins
        #expect(next.count == 2 && next.last?.expectedChangedMs == 101 && next.last?.pinned == true)
        #expect(!a3890Drawer(model, pins: pins).pinned.contains(old))
    } else {
        #expect(pins.failure == nil && PhonePins(defaults: defaults).ids == [other])
        await pins.change(true, row: row, source: source, target: target, model: model)
        #expect(pins.failure == nil && PhonePins(defaults: defaults).ids == [old, other])
        #expect(await setup.host.a3890Pins.isEmpty)
    }
    #expect(await setup.host.subscribes == watches)
}

@MainActor @Test func a3890_aReplacedRevisionOrConnectionInvalidatesTheSameLookingSwipe() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let suite = BastionID.make()
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let pins = PhonePins(defaults: defaults)
    var snapshot = phoneSnapshot(workspace: BastionID.make())
    snapshot.projects[0].kind = .git
    snapshot.supportsWorkspacePins = true
    snapshot.workspaces[0].createdMs = 100
    snapshot.workspaces[0].pin.pinned = true
    snapshot.workspaces[0].pin.changedMs = 101
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("pinned workspace") { model.hosts.first?.work.workspaces.first?.isPinned == true }
    let initial = a3890Drawer(model, pins: pins)
    let row = try #require(initial.rows.first)
    let source = try #require(initial.groupHosts.first)
    let target = try #require(initial.pinTargets[row.id])
    let swipe = try #require(PhoneDrawerSwipeTarget(row, on: source, pinned: true, pin: target))
    #expect(initial.pinned.contains(row.id) && pins.ids.isEmpty)
    var changed = snapshot.workspaces[0]
    changed.pin.changedMs += 1
    try await setup.host.pushHostEvent(.with { $0.workspaceUpserted = changed })
    await phoneEventually("the same visible pin with a new revision") { model.hosts.first?.work.workspaces.first == changed }
    let next = try #require(a3890Drawer(model, pins: pins).pinTargets[row.id])
    #expect(PhoneDrawerSwipeTarget(row, on: source, pinned: true, pin: next) != swipe)
    await pins.change(false, row: row, source: source, target: target, model: model)
    #expect(pins.failure != nil && pins.ids.isEmpty)
    pins.toggle(row.id)
    model.modelListsConnection[row.recordID, default: 0] += 1
    pins.reconcile([row.id: next], model: model)
    #expect(pins.ids.contains(row.id))
    await pins.change(false, row: row, source: source, target: next, model: model)
    let current = try #require(a3890Drawer(model, pins: pins).pinTargets[row.id])
    #expect(current.current(in: model) != nil)
    await model.stop()
    await pins.change(false, row: row, source: source, target: current, model: model)
    #expect(pins.ids.contains(row.id))
    #expect(await setup.host.a3890Pins.isEmpty)
}

#if DEBUG || targetEnvironment(simulator)
@MainActor @Test func a3890_confirmedPinsMoveOnceAndLeaveTheWorkspaceAndApprovalsAlone() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let folder = try FixtureHost.folder(in: temp.url)
    let world = FixtureWorld(workspacePins: true)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in FixtureDialer(world: world) },
        hasTailnet: { true }, timing: phoneTestTiming)
    let suite = BastionID.make()
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let pins = PhonePins(defaults: defaults)
    model.start()
    await phoneEventually("paired fixture") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    let shown = a3890Drawer(model, pins: pins)
    let row = try #require(shown.rows.first { shown.pinned.contains($0.id) })
    let source = try #require(shown.groupHosts.first)
    let before = await world.hostState()
    for pinned in [false, true] {
        let target = try #require(a3890Drawer(model, pins: pins).pinTargets[row.id])
        await pins.change(pinned, row: row, source: source, target: target, model: model)
        #expect(pins.failure == nil && pins.ids.isEmpty)
        await phoneEventually("stream reports pin choice") { a3890Drawer(model, pins: pins).pinned.contains(row.id) == pinned }
        let values = a3890Drawer(model, pins: pins)
        let results = PhoneDrawerSearchResults(query: "", values: values, actions: PhoneDrawerActions(), grouping: .groups)
        let members = results.groups.flatMap(\.rows)
        #expect(results.pinned.contains(where: { $0.id == row.id }) == pinned)
        #expect(members.contains(where: { $0.id == row.id }) != pinned)
        #expect(results.pinned.count + members.count == shown.rows.count)
        let updated = try #require(values.pinTargets[row.id]?.workspace)
        #expect(updated.groupID == row.groupID && !updated.groupID.isEmpty)
        #expect(updated.hasPin && updated.pin.pinned == pinned && updated.pin.changedMs > target.workspace.pin.changedMs)
    }
    let after = await world.hostState()
    #expect(after.seq == before.seq + 2 && before.snapshot.chats == after.snapshot.chats)
    #expect(after.snapshot.workspaceGroups == before.snapshot.workspaceGroups)
    await model.stop()
}
#endif
