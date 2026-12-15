import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

#if DEBUG || targetEnvironment(simulator)
@MainActor @Test func a3729_readyProjectsStaySeparateAndCannotFollowAChangedTarget() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let connection = try #require(setup.model.connection(ofRecord: setup.record.id))
    var mac = try #require(setup.model.hosts.first)
    mac.record.firstHostID = "paired-home"
    mac.record.deviceID = "paired-phone"
    mac.work.chats = []
    mac.work.organizations = [.with { $0.organizationID = "org"; $0.gitLoginID = "login" }]
    mac.work.projects[0].kind = .git
    mac.work.projects[0].name = "Board"
    mac.work.projects[0].organizationID = "org"
    mac.work.projects[0].originURL = "git@github.com:team/board.git"
    mac.work.workspaces[0].state = .ready
    let steps = NeedsYouFixture.progress(nowMs: NeedsYouFixture.updatedMs)
    let key = "ws-images"
    var progress = try #require(steps.first { $0.workspaceID == key })
    progress.linesAdded = 19
    progress.linesRemoved = 0
    mac.work.workspaces[0].workspaceID = key
    mac.work.workspaces[0].branch = "topic"
    mac.work.workspaces[0].name = "Images"
    mac.work.progress[key] = progress
    func item(_ host: PhoneHost, generation: Int = 0, original: PhoneDrawerRow? = nil) -> NeedsYouShipping? {
        guard let link = PhoneMachineLink(host.id, hosts: [host], connection: connection, generation: generation),
              let row = original ?? PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date()).first else { return nil }
        return NeedsYouShipping(row, on: link)
    }
    let proposal = try #require(item(mac))
    #expect(proposal.row.menu?.changes == "+19 −0")
    #expect(item(mac, generation: 1, original: proposal.row) != proposal)
    #expect(PhoneMachineLink(mac.id, hosts: [mac, mac], connection: connection, generation: 0) == nil)
    let invalid: [(inout PhoneHost) -> Void] = [
        { $0.state = .disconnected }, { $0.catchingUp = true }, { $0.host.epoch = nil },
        { $0.work.workspaces[0].state = .archived }, { $0.work.projects[0].chief = true },
        { $0.work.projects[0].originURL = "" }, { $0.work.organizations[0].gitLoginID = "" },
        { $0.work.workspaces += $0.work.workspaces }, { $0.work.projects += $0.work.projects },
        { $0.work.organizations += $0.work.organizations },
        { $0.work.progress[key]?.stage = .inReview }, { $0.work.progress[key]?.stage = .readyToMerge },
        { $0.work.progress[key]?.stage = .closed }, { $0.work.progress[key]?.stage = .merged },
        { $0.work.progress[key]?.workspaceID = "other" }, { _ = $0.work.progress[key]?.left.removeFirst() },
        { $0.work.progress[key]?.left[3].url = "https://github.com/team/board/pull/42" },
        { $0.work.progress[key]?.left[1].state = .unknown },
        { $0.work.chats = [.with { $0.workspaceID = key; $0.state = .idle; $0.pendingApprovals = 1 }] },
        { $0.work.chats = [.with { $0.workspaceID = key; $0.state = .idle; $0.queued = 1 }] },
        { $0.work.chats = [.with { $0.workspaceID = key; $0.state = .running }] }
    ]
    for edit in invalid {
        var host = mac
        edit(&host)
        #expect(item(host) == nil)
        #expect(item(host, original: proposal.row) == nil)
    }
    let changed: [(inout PhoneHost) -> Void] = [
        { $0.record.firstHostID = "replacement" }, { $0.record.deviceID = "different" },
        { $0.work.workspaces[0].branch = "other" }, { $0.work.workspaces[0].createdMs += 1 },
        { $0.work.projects[0].createdMs += 1 }, { $0.work.projects[0].originURL = "git@github.com:team/replacement.git" },
        { $0.work.organizations[0].gitLoginID = "other" }, { $0.work.progress[key]?.updatedMs += 1 }
    ]
    for edit in changed {
        var host = mac
        edit(&host)
        #expect(item(host, original: proposal.row) != proposal)
    }
    var office = mac
    office.record.id = "office"
    office.record.firstHostID = "paired-office"
    office.record.name = "Office Mac"
    office.work.progress[key]?.clearLinesAdded()
    office.work.progress[key]?.clearLinesRemoved()
    let other = try #require(item(office))
    #expect(other.row.menu?.changes == "")
    let values = NeedsYouValues.of(hosts: [mac, office], facts: [:], answers: .init(), now: Date(), proposals: [proposal, other])
    #expect(values.count == 0 && !values.isEmpty && values.shippingCount == 2 && values.manyMachines)
    #expect(NeedsYouFilter(kind: .decide).apply(to: values).visible.isEmpty)
    #expect(NeedsYouFilter(kind: .test).apply(to: values).visible.isEmpty)
    let filtered = NeedsYouFilter(kind: .do, recordID: office.id).apply(to: values)
    #expect(filtered.visible.proposals == [other] && filtered.visible.merges.isEmpty)
    #expect(filtered.counts[.all] == 1 && filtered.counts[.do] == 1)
    let project = try #require(filtered.projects.first)
    #expect(NeedsYouFilter(projectID: project.id).apply(to: values).visible.proposals == [other])
    let preview = PhoneHomeNeeds(values, machines: [])
    #expect(preview.total == 2)
}

#if os(macOS)
import AppKit

@MainActor @Test func a3729_onlyOpensShipOnTheLivePairingAndLeavesTheApprovalAlone() async throws {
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
    await phoneEventually("Keyed Mac is ready") {
        model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false
    }
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date())
    let proposals = rows.compactMap { NeedsYouShipping.current($0, model: model) }
    let item = try #require(proposals.first { $0.id.workspaceID == "ws-images" })
    let before = NeedsYouValues.of(hosts: model.hosts, facts: [:], answers: .init(), now: Date())
    let queue = NeedsYouValues.of(hosts: model.hosts, facts: [:], answers: .init(), now: Date(), proposals: proposals)
    #expect(queue.merges.contains { $0.id.workspaceID == "ws-glossary" })
    #expect(!before.asks.isEmpty && before.asks == queue.asks)
    #expect(queue.summary == before.summary && queue.count == before.count)
    #expect(queue.shippingCount == before.merges.count + proposals.count)
    for size in [DynamicTypeSize.large, PhoneTheme.largestTextSize] {
        var opened: [PhoneRootSheet] = []
        var actions = NeedsYouActions.none
        actions.showProposal = { if let sheet = $0.sheet(in: model) { opened.append(sheet) } }
        let screen = NeedsYouScreen(values: queue, actions: actions).frame(width: 320)
        let (window, root) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: size)
        defer { window.orderOut(nil) }
        let nodes = a3012Nodes(root)
        let action = try #require(nodes.first { $0.id == "needsYou.proposal.fixture.ws-images" })
        let label = action.object.accessibilityLabel?() ?? ""
        #expect(label.contains("Create PR") && label.contains("Home Mac"))
        #expect(nodes.contains { $0.id == "needsYou.shipping" })
        #expect(opened.isEmpty)
        #expect(action.press())
        #expect(opened == [.ship(item.id)])
    }
    #expect(model.gitWatchers[item.id] == nil)
    model.modelListsConnection[record.id, default: 0] += 1
    #expect(item.sheet(in: model) == nil)
    #expect(model.hosts.first?.work.chats.contains { $0.pendingApprovals > 0 } == true)
}
#endif
#endif
