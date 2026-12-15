import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

#if DEBUG || targetEnvironment(simulator)
@MainActor @Test func a3734_liveActionsVerifyTheReviewBeforeOfferingAndAgainBeforeOpening() async throws {
    let folder = try PhoneTempFolder().make()
    let record = FixtureHost.record
    try folder.records.save([record])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test",
        makeDialer: { _ in NeedsYouFixture.dialer(FixtureDialer(), setupFailed: false) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    await phoneEventually("Keyed fixture is live") {
        model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false
    }

    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date())
    let ready = NeedsYouShipping.live(rows, model: model)
    let mergeID = PhoneGitKey(recordID: record.id, workspaceID: PhoneShipSample.readyID)
    let proposalID = PhoneGitKey(recordID: record.id, workspaceID: "ws-images")
    let merge = try #require(ready[mergeID])
    let proposal = try #require(ready[proposalID])
    #expect(ready.count == 2)
    #expect(merge.row.review?.number == PhoneShipSample.git(of: mergeID.workspaceID).pullRequest.number)
    #expect(merge.sheet(in: model) == .ship(mergeID))
    #expect(proposal.sheet(in: model) == .ship(proposalID))
    #expect(model.gitWatchers.isEmpty)
    let machines = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let queue = NeedsYouValues.of(hosts: model.hosts, facts: [:], answers: .init(), now: Date(), shipping: ready)
    let none = NeedsYouValues.of(hosts: model.hosts, facts: [:], answers: .init(), now: Date(), shipping: [:])
    #expect(queue.merges.map(\.id) == [mergeID] && queue.proposals.map(\.id) == [proposalID])
    #expect(none.shippingCount == 0 && none.asks == queue.asks && queue.count == none.count)
    var home = PhoneHomeValues.of(rows: rows, needsYou: queue, machines: machines, hosts: model.hosts)
    home.shippingTargets = ready
    #expect(home.canShip(merge.row) && home.canShip(proposal.row) && home.ship.count == 2)
    home.shippingTargets = [:]
    #expect(home.ship.isEmpty && home.shipping.contains(merge.row))

    let connection = try #require(model.connection(ofRecord: record.id))
    let host = try #require(model.hosts.first)
    let generation = model.modelListsConnection[record.id, default: 0]
    var second = host
    second.record.id = "other"
    #expect(PhoneMachineLink(record.id, hosts: [host, second], connection: connection, generation: generation) == nil)
    let id = mergeID.workspaceID
    let progress = try #require(host.work.progress[id])
    let pr = try #require(progress.left.firstIndex { $0.id == "pr_open" })
    let done = try #require(progress.left.firstIndex { $0.id == "merge" })
    let changes: [(inout PhoneHost) -> Void] = [
        { $0.work.progress[id]?.left[pr].url = "https://github.com/other/bastion/pull/205" },
        { $0.work.progress[id]?.left[done].url = "https://github.com/bastion-sample/bastion/pull/777" },
        { $0.work.progress[id]?.left[done].state = .done },
        { $0.work.progress[id]?.left[pr].state = .unknown },
        { $0.work.progress[id]?.stage = .inReview },
        { $0.work.progress[id]?.left.append(progress.left[pr]) },
        { $0.work.chats.append(.with { $0.workspaceID = id; $0.state = .idle; $0.pendingApprovals = 1 }) },
        { $0.work.chats.append(.with { $0.workspaceID = id; $0.state = .idle; $0.queued = 1 }) }
    ]
    for edit in changes {
        var changed = host
        edit(&changed)
        let link = try #require(PhoneMachineLink(host.id, hosts: [changed], connection: connection, generation: generation))
        let latest = PhoneRoot.drawerRows(hosts: [changed], facts: [:], now: Date())
        let fresh = try #require(latest.first { $0.workspace.id == id })
        #expect(NeedsYouShipping(fresh, on: link) == nil)
        #expect(NeedsYouShipping(merge.row, on: link) == nil)
    }
    model.modelListsConnection[record.id, default: 0] += 1
    #expect(merge.sheet(in: model) == nil)
    #expect(proposal.sheet(in: model) == nil)
    #expect(model.gitWatchers.isEmpty)
}
#endif
