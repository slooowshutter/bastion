import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@Test func a3193_busyPreviewListsOnlyItsOwnRunningChatsAndTerminals() async throws {
    let world = FixtureWorld()
    let before = await world.hostState()
    let id = PhoneSample.chatWorkspace.id
    let busy = try await world.archiveReview(id)
    #expect(busy.preview.runningChats == ["tab-review", "tab-rule"])
    #expect(busy.preview.liveTerminals == PhoneTerminalSample.tabs.map(\.id).sorted())
    #expect(busy.preview.lost.isEmpty)
    await #expect(throws: FixtureRefusal.self) {
        try await world.archive(.with { $0.workspaceID = id }, reviewed: busy, now: Date())
    }
    await #expect(throws: FixtureRefusal.self) { try await world.archiveReview("no-such-workspace") }
    await #expect(throws: FixtureRefusal.self) { try await world.restore(id) }
    let after = await world.hostState()
    #expect(before.snapshot == after.snapshot)
    #expect(before.seq == after.seq)
}

@Test func a3193_refuseProtectedUnavailableMovedAndWrongBranch() async throws {
    let world = FixtureWorld()
    let original = await world.hostState().snapshot
    let id = "ws-cap"
    let index = try #require(original.workspaces.firstIndex { $0.workspaceID == id })
    let git = try #require(await world.git(id)?.state)
    let invalid: [(inout BNHostSnapshot) -> Void] = [
        { $0.projects[0].kind = .folder }, { $0.projects[0].chief = true }, { $0.chief.workspaceID = id },
        { $0.workspaces[index].projectID = "" }, { $0.workspaces[index].state = .moving },
        { $0.workspaces[index].movedToHostID = "elsewhere" }, { $0.workspaces[index].state = .archiving },
        { $0.workspaces[index].state = .failed }, { $0.workspaces[index].branch = "different" },
        { $0.workspaces.append($0.workspaces[index]) },
    ]
    for change in invalid {
        var host = original
        change(&host)
        #expect(throws: FixtureRefusal.self) { try FixtureArchive(id, snapshot: host, git: git, generation: 0) }
    }
    #expect(throws: FixtureRefusal.self) { try FixtureArchive(id, snapshot: original, git: nil, generation: 0) }
}

@Test func a3193_rechecksTheWorkspaceAndRejectsUnsupportedChoicesAndStalePreviews() async throws {
    let world = FixtureWorld()
    let now = Date()
    let id = "ws-cap"
    let request = BNArchiveWorkspace.with { $0.workspaceID = id }
    let first = try await world.archiveReview(id)
    #expect(first.workspace.projectID == "proj-fixture")
    #expect(first.workspace.branch == "bern/remove-member-cap")
    #expect(first.preview == BNArchivePreview())
    var unsupported = request
    unsupported.choices = [.with { $0.path = "anything"; $0.choice = .delete }]
    await #expect(throws: FixtureRefusal.self) { try await world.archive(unsupported, reviewed: first, now: now) }
    await #expect(throws: FixtureRefusal.self) { try await world.archive(request, reviewed: nil, now: now) }
    _ = try #require(await world.createChat(in: id, agent: "claude", now: now))
    await #expect(throws: FixtureRefusal.self) { try await world.archive(request, reviewed: first, now: now) }

    let latest = try await world.archiveReview(id)
    let result = try await world.archive(request, reviewed: latest, now: now)
    #expect(result.workspace.state == .archived)
    #expect(result.workspace.archivedMs > 0)
    await #expect(throws: FixtureRefusal.self) { try await world.archiveReview(id) }
    let restored = try await world.restore(id)
    #expect(restored.workspace == first.workspace)
    await #expect(throws: FixtureRefusal.self) { try await world.restore(id) }
    await #expect(throws: FixtureRefusal.self) { try await world.archive(request, reviewed: latest, now: now) }
    let checked = try await world.archiveReview(id)
    let again = try await world.archive(request, reviewed: checked, now: now)
    #expect(again.workspace.archivedMs > result.workspace.archivedMs)
}

@MainActor private final class A3193Host {
    var phone = PhoneHost(
        record: FixtureHost.record, state: .ready, row: nil, host: HostState(), work: WorkState(), catchingUp: false)
    var updates: [BNWorkspace] = []

    func receive(_ event: ConnectionEvent) {
        guard case .host(let message) = event else { return }
        _ = HostStore.reduce(&phone.host, message)
        WorkStore.reduce(&phone.work, message)
        if case .hostEvent(let change)? = message.body, case .workspaceUpserted(let workspace)? = change.event {
            updates.append(workspace)
        }
    }

    func actions(_ connection: Connection) -> PhoneArchiveActions {
        PhoneArchiveActions(hosts: { [self.phone] }) { target in
            let id = target.id.workspaceID
            return PhoneArchiveConnection(
                id: ObjectIdentifier(connection),
                preview: { try await connection.previewArchive(workspaceID: id) },
                archive: { try await connection.archiveWorkspace(workspaceID: id, choices: $0) },
                restore: { try await connection.restoreWorkspace(workspaceID: id) })
        }
    }
}

@MainActor @Test func a3193_confirmAndUndoViaTheKeyedFixturePublishTheWorkspaceTransitions() async throws {
    let world = FixtureWorld()
    let before = await world.hostState()
    let record = FixtureHost.record
    let key = try #require(KeyProofs.bytes(hex: FixtureHost.hostKeyHex))
    let credentials = KeyedCredentials(
        deviceID: record.deviceID, build: "test", hostRecordID: record.id, account: record.id,
        hostID: FixtureHost.hostID, hostKey: key, keys: try FixtureHost.keys(), hasTailnet: { true })
    let connection = Connection(dialer: FixtureDialer(world: world), keyed: credentials, timing: phoneTestTiming)
    let host = A3193Host()
    let drain = Task { for await event in connection.events { host.receive(event) } }
    defer { drain.cancel() }
    await connection.start()
    await phoneEventually("workspace reset") { !host.phone.work.workspaces.isEmpty }
    let workspace = try #require(host.phone.work.workspaces.first { $0.workspaceID == "ws-cap" })
    let target = try #require(PhoneArchiveTarget(workspace, on: host.phone))
    let actions = host.actions(connection)
    let flow = PhoneArchiveFlow()
    await flow.preview(target, actions: actions)
    guard case .review(let review) = flow.step else { throw PhoneTestFailure(flow.message ?? "missing archive preview") }
    #expect(review.target == target)
    #expect(review.preview == BNArchivePreview())
    #expect(await world.hostState().seq == before.seq)
    #expect(host.updates.isEmpty)
    let undo = PhoneArchiveUndo()
    undo.active = true
    let start = ContinuousClock.now
    await flow.confirm(review, actions: actions) { undo.show($0, source: $1, now: start) }
    await phoneEventually("archived event") { host.updates.last?.state == .archived }
    let offer = try #require(undo.offer)
    #expect(PhoneArchiveTarget.archived(on: host.phone) == [offer.target])
    let archived = await world.hostState().snapshot
    #expect(archived.workspaces.first { $0.workspaceID == workspace.workspaceID } == host.updates.last)
    undo.request(offer, actions: actions, now: start)
    #expect(undo.confirmation?.id == offer.id)
    #expect(await world.hostState().snapshot == archived)
    await undo.restore(offer, actions: actions)
    await phoneEventually("ready event") { host.updates.last?.state == .ready }
    #expect(undo.failure == nil)
    #expect(host.updates.map(\.state) == [.archiving, .archived, .restoring, .ready])
    #expect(host.updates.map(\.step) == [.archive, .unspecified, .restore, .unspecified])
    #expect(host.updates.allSatisfy { $0.workspaceID == workspace.workspaceID && $0.branch == workspace.branch })
    #expect(PhoneArchiveTarget.archived(on: host.phone).isEmpty)
    let after = await world.hostState()
    #expect(after.snapshot == before.snapshot)
    #expect(after.seq == before.seq + UInt64(host.updates.count))
    await connection.stop()
}
