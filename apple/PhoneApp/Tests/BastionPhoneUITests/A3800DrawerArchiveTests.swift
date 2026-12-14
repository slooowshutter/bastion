import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3800_matchingNamesStillRequireTheExactArchiveAndCurrentMac() async throws {
    let folder = try PhoneTempFolder().make()
    let keys = MemoryDeviceKeys()
    let home = PhoneTestHost()
    let office = PhoneTestHost()
    var snapshot = phoneSnapshot()
    snapshot.projects[0].kind = .git
    snapshot.projects[0].originURL = "https://github.com/team/one.git"
    var second = snapshot.projects[0]
    second.projectID = "only-archived"
    second.originURL = "git@github.com:team/two.git"
    snapshot.projects.append(second)
    var archived = snapshot.workspaces[0]
    archived.workspaceID = "saved"
    archived.state = .archived
    archived.archivedMs = 1_000
    var other = archived
    other.workspaceID = "other"
    other.projectID = second.projectID
    snapshot.workspaces += [archived, other]
    await home.set(snapshot: snapshot)
    await office.set(snapshot: snapshot)
    let url = try #require(URL(string: "ws://127.0.0.1:7434/v1/socket"))
    let local = try await pairedRecord(id: "home", name: "Mac", host: home, keys: keys)
    let remote = try await pairedRecord(id: "office", name: "Mac", url: url, host: office, keys: keys)
    try folder.records.save([local, remote])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test",
        makeDialer: { PhoneTestDialer(host: $0 == url ? office : home, url: $0) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    await phoneEventually("Four real archives on two Macs") { PhoneDrawerArchive.listing(model).count == 4 }
    let listing = PhoneDrawerArchive.listing(model)
    #expect(!listing.partial && listing.groups.count == 4)
    #expect(Set(listing.groups.compactMap(\.heading)).count == 4)
    let group = try #require(listing.groups.first { $0.id.recordID == remote.id && $0.id.projectID == archived.projectID })
    let row = try #require(group.rows.first)
    let title = try #require(group.heading)
    #expect(title.contains("team/one") && title.contains("Mac"))
    #expect(row.workspace == archived)
    let connection = try #require(model.connection(ofRecord: remote.id))
    let wrong = try #require(model.connection(ofRecord: local.id))
    typealias Choice = PhoneRailArchive.Choice
    let choice = Choice(row: row, project: group.project, epoch: group.epoch, connection: connection, heading: title)
    #expect(choice.current(model))
    let moved = Choice(row: row, project: group.project, epoch: group.epoch, connection: wrong, heading: title)
    let old = Choice(row: row, project: group.project, epoch: group.epoch &+ 1, connection: connection, heading: title)
    #expect(!moved.current(model) && !old.current(model))
    let flow = PhoneArchiveFlow()
    await moved.restore(model, flow: flow)
    await old.restore(model, flow: flow)
    var changed = archived
    changed.startRef = "another-base"
    try await office.pushHostEvent(.with { $0.workspaceUpserted = changed })
    await phoneEventually("Even a changed field outside the name and branch invalidates confirmation") {
        !choice.current(model)
    }
    await choice.restore(model, flow: flow)
    changed = archived
    changed.archivedMs += 1
    try await office.pushHostEvent(.with { $0.workspaceUpserted = changed })
    await phoneEventually("Later archive replaces the original") {
        group.project.current(model)?.work.workspaces.first { $0.workspaceID == archived.workspaceID }?.archivedMs == changed.archivedMs
    }
    #expect(!choice.current(model))
    let next = try #require(PhoneDrawerArchive.listing(model).groups.first { $0.id == group.id }?.rows.first)
    let latest = Choice(row: next, project: group.project, epoch: group.epoch, connection: connection, heading: title)
    #expect(latest.current(model))
    model.modelListsConnection[remote.id, default: 0] += 1
    await latest.restore(model, flow: flow)
    #expect(!latest.current(model) && flow.step == .idle)
    for mac in [home, office] {
        let writes = await mac.commands.filter { if case .restoreWorkspace = $0 { return true }; return false }
        #expect(writes.isEmpty)
    }
    await model.stop()
    #expect(PhoneDrawerArchive.listing(model).count == 0)
}

#if DEBUG || targetEnvironment(simulator)
@MainActor @Test func a3800_disclosureDoesNotRestoreAndUndoMustFinishBeforeConfirmation() async throws {
    let folder = try PhoneTempFolder().make()
    try folder.records.save([FixtureHost.record])
    let world = FixtureWorld()
    let id = "ws-cap"
    let preview = try await world.archiveReview(id)
    let saved = try await world.archive(.with { $0.workspaceID = id }, reviewed: preview, now: Date().addingTimeInterval(-60))
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in FixtureDialer(world: world) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    await phoneEventually("Verified fixture archive") { PhoneDrawerArchive.listing(model).count == 1 }
    let group = try #require(PhoneDrawerArchive.listing(model).groups.first)
    let row = try #require(group.rows.first)
    #expect(row.workspace == saved.workspace)
    #expect(row.detail(Date()).contains("ago"))
    let connection = try #require(model.connection(ofRecord: group.id.recordID))
    let choice = PhoneRailArchive.Choice(row: row, project: group.project, epoch: group.epoch,
                                         connection: connection, heading: group.heading)
    #expect(choice.current(model))
    #if os(macOS)
    let undo = PhoneArchiveUndo()
    undo.active = true
    let source = try PhoneArchiveActions.live(model).current(row.target, restoring: true)
    undo.show(row.target, source: source)
    let view = PhoneDrawerArchive(model: model, undo: undo, restoring: .constant(nil), active: { true }, openAll: {})
    let (window, root) = PhoneSnapshot.laidOutView(of: view.frame(width: 260), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let fold = try #require(a3012Nodes(root).first { $0.id == "drawer.archived.toggle" })
    #expect(a3012Nodes(root).contains { $0.id == "drawer.archived" })
    let restoreID = "drawer.restore.fixture.ws-cap"
    #expect(!a3012Nodes(root).contains { $0.id == restoreID })
    #expect(fold.press())
    await phoneEventually("Restore blocked during Undo") {
        a3012Nodes(root).first { $0.id == restoreID }?.object.isAccessibilityEnabled?() == false
    }
    undo.clear()
    await phoneEventually("Restore available after Undo") {
        a3012Nodes(root).first { $0.id == restoreID }?.object.isAccessibilityEnabled?() == true
    }
    #expect(fold.press())
    await phoneEventually("Folding sends nothing") { !a3012Nodes(root).contains { $0.id == restoreID } }
    #endif
    #expect(choice.current(model))
    let flow = PhoneArchiveFlow()
    await choice.restore(model, flow: flow)
    #expect(flow.step == .restored(row.target))
    await phoneEventually("Removed from archived after the Mac's event") { PhoneDrawerArchive.listing(model).count == 0 }
    #expect(!choice.current(model))
    let again = PhoneArchiveFlow()
    await choice.restore(model, flow: again)
    #expect(again.step == .idle)
}
#endif
