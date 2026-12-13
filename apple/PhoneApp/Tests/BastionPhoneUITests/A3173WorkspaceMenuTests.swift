import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3173Snapshot() -> BNHostSnapshot {
    var snapshot = phoneSnapshot(lastSeq: 5)
    snapshot.projects[0].kind = .git
    snapshot.projects[0].originURL = PhoneShipSample.repository
    snapshot.projects[0].organizationID = "org"
    snapshot.organizations = [.with { $0.organizationID = "org"; $0.gitLoginID = "login" }]
    snapshot.terminals = [.with { $0.terminalID = "term"; $0.workspaceID = "ws-1"; $0.state = .running }]
    snapshot.workspaceProgress = [.with {
        $0.workspaceID = "ws-1"
        $0.stage = .inReview
        $0.linesAdded = 8
        $0.linesRemoved = 0
        $0.left = [.with { $0.id = "pr_open"; $0.url = PhoneShipSample.merged.details.pullRequest.url }]
    }]
    for (id, state) in [("other", BNSessionState.exited), ("empty", .idle), ("busy", .running), ("ask", .requiresAction)] {
        var chat = snapshot.chats[0]
        chat.chatID = id
        chat.state = state
        if id == "empty" { chat.lastSeq = 0 }
        snapshot.chats.append(chat)
    }
    return snapshot
}

@MainActor @Test func a3173_readsOnlyTheVisibleSequencesOfThisRecordAndRoutesWithoutACommand() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    let home = PhoneTestHost()
    let office = PhoneTestHost()
    let snapshot = a3173Snapshot()
    var records: [HostRecord] = []
    for (name, host) in [("home", home), ("office", office)] {
        await host.set(snapshot: snapshot)
        let url = try #require(URL(string: "ws://127.0.0.1:\(name == "home" ? 7433 : 7434)/v1/socket"))
        records.append(try await pairedRecord(id: name, url: url, host: host, keys: keys))
    }
    try folder.records.save(records)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { PhoneTestDialer(host: $0.port == 7434 ? office : home, url: $0) },
        hasTailnet: { true }, timing: phoneTestTiming, makeTerminalSurface: { PhoneRecordingSurface() })
    model.start()
    await phoneEventually("paired hosts") { model.hosts.count == 2 && model.hosts.allSatisfy { $0.state == .ready && !$0.catchingUp } }
    func row(_ record: String) throws -> PhoneDrawerRow {
        let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date())
        return try #require(rows.first { $0.recordID == record })
    }
    let source = try #require(PhoneDrawerGroups.live(model).first { $0.recordID == "office" })
    let other = try #require(PhoneDrawerGroups.live(model).first { $0.recordID == "home" })
    let shown = try row("office")
    let host = try #require(shown.currentHost(source, in: model))
    #expect(shown.currentHost(other, in: model) == nil)
    #expect(shown.workspace.branch == snapshot.workspaces[0].branch)
    #expect(shown.menu?.changes == "+8 −0")
    #expect(shown.menu?.shipTitle(shown.stage) == "PR #205")
    #expect(shown.terminalPath(on: host) == [
        .chat(recordID: "office", workspaceID: "ws-1"), .terminal(recordID: "office", workspaceID: "ws-1")
    ])
    #expect(shown.shipSheet(on: host) == .ship(.init(recordID: "office", workspaceID: "ws-1")))
    #expect(model.chat == nil && model.terminal == nil && model.gitWatchers.isEmpty)
    #expect(await office.subscribes.allSatisfy { $0 == "host" })

    var restricted = snapshot.projects[0]
    restricted.kind = .unspecified
    try await office.pushHostEvent(.with { $0.projectUpserted = restricted })
    await phoneEventually("project changed") { (try? row("office").menu?.ready) == false }
    model.markRead(shown, on: source)
    #expect(model.hosts.allSatisfy { $0.drawerReads.isEmpty })
    try await office.pushHostEvent(.with { $0.projectUpserted = snapshot.projects[0] })
    await phoneEventually("project available") { (try? row("office").menu?.ready) == true }

    var next = snapshot.chats[0]
    next.lastSeq += 1
    try await office.pushHostEvent(.with { $0.chatUpserted = next })
    await phoneEventually("new event") { (try? row("office").chats.first { $0.id == next.chatID }?.unread?.lastSeq) == next.lastSeq }
    model.markRead(shown, on: other)
    #expect(model.hosts.allSatisfy { $0.drawerReads.isEmpty })
    model.markRead(shown, on: source)
    let after = try row("office")
    #expect(after.chats.filter { $0.state == .unread }.map(\.id) == [next.chatID])
    let untouched = try row("home")
    #expect(untouched.chats.filter { $0.state == .unread }.count == 2)
    let read = try #require(after.currentHost(source, in: model)).drawerReads
    #expect(read.count == 2 && read[next.chatID]?.lastSeq == 5)
    model.markRead(after, on: source)
    model.markRead(shown, on: source)
    let done = try row("office")
    #expect(done.chats.allSatisfy { $0.unread == nil })
    #expect(done.chats.first { $0.id == "busy" }?.state == .working)
    #expect(done.chats.first { $0.id == "ask" }?.state == .needsYou)
    #expect(model.chat == nil && model.terminal == nil && model.chatFacts.isEmpty)

    PhoneRoot.terminalScreenOpened(model: model, recordID: "home", workspaceID: "ws-1")
    PhoneRoot.terminalScreenOpened(model: model, recordID: "office", workspaceID: "ws-1")
    #expect(model.terminalRecordID == "office")
    #expect(PhoneRoot.terminalValues(of: model, recordID: "home", workspaceID: "ws-1") == nil)
    await phoneEventually("the selected terminal") { await office.activeStreams().contains("term:term") }
    var replacement = snapshot.workspaces[0]
    replacement.createdMs += 1
    try await office.pushHostEvent(.with { $0.workspaceUpserted = replacement })
    await phoneEventually("workspace replaced") { shown.currentHost(source, in: model) == nil }
    let current = try row("office")
    await model.stop()
    #expect(current.currentHost(source, in: model) == nil)
}

@MainActor @Test func a3173_emptyAndRestrictedRowsAndStaleShippingFacts() throws {
    let snapshot = a3173Snapshot()
    var host = NeedsYouChiefSample.host
    host.work.chief = ChiefState()
    host.work.projects = snapshot.projects
    host.work.organizations = snapshot.organizations
    host.work.workspaces = snapshot.workspaces
    host.work.chats = []
    host.host.terminals = []
    host.work.progress["ws-1"] = snapshot.workspaceProgress[0]
    func row() throws -> PhoneDrawerRow {
        try #require(PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date()).first)
    }
    let shown = try row()
    #expect(shown.chats.isEmpty && shown.terminalPath(on: host) == nil)
    #expect(shown.shipSheet(on: host) != nil)
    host.work.chats = snapshot.chats
    let failed = PhoneChatFacts(seenSeq: 0, lastTurnFailed: true, approvalTool: "")
    let failure = try #require(PhoneRoot.drawerRows(hosts: [host], facts: ["chat-1": failed], now: Date()).first)
    #expect(failure.chats.first { $0.id == "chat-1" }?.state == .failed)
    #expect(failure.chats.compactMap(\.unread).count == 1)
    host.work.progress["ws-1"]?.stage = .readyToMerge
    #expect(shown.shipSheet(on: host) == nil)
    let merge = try row()
    #expect(merge.menu?.shipTitle(merge.stage) == "Merge PR…")
    host.work.progress["ws-1"]?.left = []
    #expect(merge.shipSheet(on: host) == nil)
    host.work.progress["ws-1"]?.workspaceID = "wrong"
    let wrong = try row()
    #expect(wrong.menu?.pull == nil && wrong.menu?.changes.isEmpty == true)
    #expect(wrong.shipSheet(on: host) == nil)
    host.work.progress = [:]
    host.work.organizations[0].gitLoginID = ""
    let unavailable = try row()
    #expect(unavailable.menu?.canShip == false && unavailable.shipSheet(on: host) == nil)
    host.work.workspaces[0].state = .creating
    let creating = try row()
    #expect(creating.menu?.ready == false && creating.archive == nil)
}
