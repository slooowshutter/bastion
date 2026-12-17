import SwiftUI
import Testing
#if os(macOS)
import AppKit
#endif
@testable import BastionKit
@testable import BastionPhoneUI

private actor A4570Replies {
    private(set) var requests: [BNUsageQuery] = []
    private var pending: (BNCommand, PhoneTestWire)?

    func hold(_ command: BNCommand, query: BNUsageQuery, on wire: PhoneTestWire) {
        requests.append(query)
        pending = (command, wire)
    }

    func release(cut: Bool = false) async throws {
        guard let (command, wire) = pending, let query = requests.last,
              let space = query.filter.first(where: { $0.key == .workspace })?.values.first,
              let chats = query.filter.first(where: { $0.key == .chat })?.values
        else { throw PhoneTestFailure("Missing family query") }
        pending = nil
        var reply = BNHostMessage()
        reply.commandResult.commandID = command.commandID
        reply.commandResult.usageReport.cut = cut
        reply.commandResult.usageReport.rows = chats.enumerated().map { index, id in
            .with {
                $0.chatID = id
                $0.turnID = "turn"
                $0.keys = [space, id + "/turn", "completed", "reported", "reported"]
                $0.tsMs = query.toMs - 1
                $0.turns = 1
                $0.durationMs = 10
                $0.costReportedUsd = Double(index + 1)
                $0.inputNew.reported = 1
                $0.inputNew.value = UInt64(index + 1) * 10
                $0.cacheRead.reported = 1
                $0.cacheWrite.reported = 1
                $0.output.reported = 1
                $0.reasoning.reported = 1
            }
        }
        await wire.push(try FrameCodec.encode(reply))
    }
}

private struct A4570Dialer: TransportDialer {
    let host: PhoneTestHost
    let replies: A4570Replies
    var endpoint: URL? { phoneTestURL }

    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return Link(inner: PhoneTestTransport(host: host, dial: dial, wire: wire), replies: replies)
    }

    struct Link: Transport {
        let inner: PhoneTestTransport
        let replies: A4570Replies

        func send(_ frame: Data) async throws {
            if case .message(let message) = try FrameCodec.decodeFromClient(frame),
               case .command(let command)? = message.body, case .usageQuery(let query)? = command.body {
                await replies.hold(command, query: query, on: inner.wire)
            } else {
                try await inner.send(frame)
            }
        }

        func receive() async throws -> Data? { try await inner.receive() }
        func close() async { await inner.close() }
    }
}

@MainActor private final class A4570Visit {
    let folder: PhoneTempFolder
    let host: PhoneTestHost
    let model: PhoneModel
    let replies: A4570Replies
    let source: PhoneWorkspaceTurnsSource
    let request: PhoneModelSpendSource.Request
    let space: BNWorkspace
    let chats: [BNChat]
    var row: PhoneMachineRow?
    var expanded = true

    init() async throws {
        let folder = try PhoneTempFolder().make()
        let host = PhoneTestHost()
        let keys = MemoryDeviceKeys()
        let record = try await pairedRecord(name: "Home Mac", host: host, keys: keys)
        try folder.records.save([record])
        var snapshot = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make(), lastSeq: 2)
        snapshot.projects[0].kind = .git
        snapshot.projects[0].projectID = BastionID.make()
        snapshot.projects[0].organizationID = BastionID.make()
        snapshot.projects[0].createdMs = 1
        snapshot.workspaces[0].projectID = snapshot.projects[0].projectID
        snapshot.workspaces[0].createdMs = 2
        snapshot.chats[0].createdMs = 3
        snapshot.chats[0].agent = "claude"
        for (name, parent) in [("Child", 0), ("Nested", 1), ("Other", -1)] {
            var chat = snapshot.chats[0]
            chat.chatID = BastionID.make()
            chat.createdMs += UInt64(snapshot.chats.count)
            chat.parentChatID = parent < 0 ? "" : snapshot.chats[parent].chatID
            chat.title = name
            snapshot.chats.append(chat)
        }
        await host.set(snapshot: snapshot)
        let replies = A4570Replies()
        let model = PhoneModel(records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
                               colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in A4570Dialer(host: host, replies: replies) },
                               hasTailnet: { true }, timing: phoneTestTiming)
        model.start()
        model.setActive(true, chatID: nil)
        await phoneEventually("the verified Mac and its chats") {
            PhoneUsageSource.live(recordID: record.id, model: model)?.turns?.turnClock?() != nil
                && model.hosts.first?.work.chats.count == snapshot.chats.count
        }
        let live = try #require(PhoneUsageSource.live(recordID: record.id, model: model))
        self.folder = folder
        self.host = host
        self.model = model
        self.replies = replies
        source = try #require(live.turns)
        request = .init(attempt: UUID(), id: try #require(live.models?.id), period: .week,
                        range: PhoneUsageRange(.week, now: live.now, timeZone: .gmt), zone: .gmt)
        space = snapshot.workspaces[0]
        chats = snapshot.chats
        row = PhoneMachineRow(recordID: record.id, machine: PhoneRoot.machine(of: record),
                              address: PairingAddress.text(of: record.endpoint), link: .connected)
    }

    func stop() async {
        await model.stop()
        folder.remove()
    }

    var section: PhoneWorkspaceTurns {
        .init(source: source, request: request, workspaces: [space.workspaceID: space], selected: { self.row })
    }

    func replace(_ chat: BNChat) async throws {
        try await host.pushHostEvent(.with { $0.chatUpserted = chat })
        await phoneEventually("changed chat on the selected Mac") { self.model.hosts.first?.work.chats.contains(chat) == true }
    }

    func advanceNestedSession() async throws {
        let child = chats[2]
        var reset = phoneSession(chat: child.chatID, seq: child.lastSeq)
        reset.chat = child
        await host.set(session: reset, for: child.chatID)
        model.watchChat(child.chatID, on: source.link.source.recordID)
        defer { model.unwatchChat() }
        await phoneEventually("nested session mounted") { self.model.chat?.state.lastSeq == child.lastSeq && !self.model.chatCatchingUp }
        let start = phoneTurn("next", from: child.lastSeq + 1, status: .completed)[0]
        try await host.pushSessionEvent(start, chat: child.chatID)
        await phoneEventually("nested session advanced before host") {
            self.model.hosts.first?.sessionTurns[child.chatID]?.seq == start.seq
        }
    }
}

@MainActor @Test func a4570_onlyTheChosenFamilyUsesOneQueryForTheOriginalWeek() async throws {
    let visit = try await A4570Visit()
    defer { Task { await visit.stop() } }
    let id = visit.space.workspaceID
    let prepared = visit.section.family(id, expanded: { visit.expanded })
    let family = try #require(prepared)
    let query = try #require(family.prepare(visit.chats[0].chatID))
    #expect(family.prepare(visit.chats[1].chatID) == nil)
    #expect(family.prepare(visit.chats[3].chatID) == nil)
    #expect(visit.section.family(BastionID.make(), expanded: { true }) == nil)
    #expect(await visit.replies.requests.isEmpty)
    let read = Task { try await family.read(query) }
    await phoneEventually("one family query") { await visit.replies.requests.count == 1 }
    let actual = try #require(await visit.replies.requests.first)
    #expect(actual.filter.map(\.key) == [.workspace, .chat])
    #expect(actual.filter.map(\.values) == [[id], visit.chats.prefix(3).map(\.chatID)])
    #expect(actual.fromMs == visit.request.range.tokensFromMs && actual.toMs == visit.request.range.toMs)
    try await visit.replies.release()
    let report = try await read.value
    for (index, chat) in visit.chats.prefix(3).enumerated() {
        let own = try #require(report.summary(for: chat.chatID, includingChildren: false))
        #expect(own.contains(WorkspaceSpend.reportedDollars(Double(index + 1))))
        #expect(own.contains("\((index + 1) * 10) reported tokens") && !own.contains("today"))
    }
    #expect(report.summary(for: visit.chats[3].chatID, includingChildren: false) == nil)
    #expect(await visit.replies.requests.count == 1)
}

@MainActor @Test func a4570_rechecksTheObservedFamilyAndLiveVisitBeforeSending() async throws {
    let visit = try await A4570Visit()
    defer { Task { await visit.stop() } }
    let prepared = visit.section.family(visit.space.workspaceID, expanded: { visit.expanded })
    let family = try #require(prepared)
    let root = visit.chats[0].chatID
    let query = try #require(family.prepare(root))
    var unconfirmed = visit.source
    unconfirmed.turnClock = nil
    let id = visit.space.workspaceID
    let section = PhoneWorkspaceTurns(source: unconfirmed, request: visit.request,
                                      workspaces: [id: visit.space], selected: { visit.row })
    #expect(section.family(id, expanded: { true })?.prepare(root) == nil)
    let row = visit.row
    visit.row = nil
    #expect(family.prepare(root) == nil)
    visit.row = row
    visit.expanded = false
    #expect(family.prepare(root) == nil)
    visit.expanded = true
    let mutations: [(inout BNChat) -> Void] = [
        { $0.createdMs += 1 }, { $0.nativeSessionID = BastionID.make() }, { $0.model = "changed" },
        { $0.workspaceID = BastionID.make() }, { $0.parentChatID = root }, { $0.parentChatID = "" }
    ]
    for mutate in mutations {
        var nested = visit.chats[2]
        mutate(&nested)
        try await visit.replace(nested)
        #expect(family.prepare(root) == nil)
    }
    do {
        _ = try await family.read(query)
        Issue.record("The previous family is no longer eligible")
    } catch is CancellationError {}
    #expect(await visit.replies.requests.isEmpty)
}

@MainActor @Test func a4570_aConflictingCompletionAtTheHostBoundaryCannotConfirmAFamily() async throws {
    let visit = try await A4570Visit()
    defer { Task { await visit.stop() } }
    let child = visit.chats[2]
    let host = try #require(visit.model.hosts.first)
    let completed = phoneTurn("other", from: child.lastSeq - 1, status: .completed)[1]
    let boundary = try #require(PhoneLastTurn(completed, chat: child, on: host))
    var source = visit.source
    source.sessionTurns = { [child.chatID: boundary] }
    let id = visit.space.workspaceID
    let section = PhoneWorkspaceTurns(source: source, request: visit.request, workspaces: [id: visit.space], selected: { visit.row })
    let prepared = section.family(id, expanded: { true })
    let family = try #require(prepared)
    #expect(family.prepare(visit.chats[0].chatID) == nil)
    #expect(await visit.replies.requests.isEmpty)
}

@MainActor @Test(arguments: ["branch", "workspace", "generation", "visit", "dismissal", "closed session"])
func a4570_rechecksEveryHeldReply(_ change: String) async throws {
    let visit = try await A4570Visit()
    defer { Task { await visit.stop() } }
    let prepared = visit.section.family(visit.space.workspaceID, expanded: { visit.expanded })
    let family = try #require(prepared)
    let query = try #require(family.prepare(visit.chats[0].chatID))
    let read = Task { try await family.read(query) }
    await phoneEventually("a held family query") { await visit.replies.requests.count == 1 }
    switch change {
    case "branch":
        var child = visit.chats[1]
        child.nativeSessionID = BastionID.make()
        try await visit.replace(child)
    case "workspace":
        var space = visit.space
        space.branch += "-replacement"
        try await visit.host.pushHostEvent(.with { $0.workspaceUpserted = space })
        await phoneEventually("changed branch") { visit.model.hosts.first?.work.workspaces.contains(space) == true }
    case "generation":
        visit.model.modelListsConnection[visit.source.link.source.recordID, default: 0] += 1
    case "closed session":
        try await visit.advanceNestedSession()
        #expect(visit.model.chat == nil)
    case "visit": visit.expanded = false
    default: visit.row = nil
    }
    try await visit.replies.release()
    do {
        _ = try await read.value
        Issue.record("Accepted a stale \(change) reply")
    } catch is CancellationError {}
    #expect(family.prepare(query.rootID) == nil)
    #expect(await visit.replies.requests.count == 1)
}

#if os(macOS)
@MainActor @Test func a4570_compactLargestTextRequiresATapAndShowsVerifiedIndividualCosts() async throws {
    let visit = try await A4570Visit()
    defer { Task { await visit.stop() } }
    let prepared = visit.section.view(visit.space.workspaceID, visit: UUID(), expanded: { visit.expanded })
    let view = try #require(prepared)
    let (window, root) = PhoneSnapshot.laidOutView(of: view.frame(width: 320), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == id }
    }
    let lead = visit.chats[0].chatID
    let show = "usage.turns.family.read." + lead
    let total = "usage.turns.family.total."
    await phoneEventually("explicit family disclosure") { node(show) != nil }
    #expect(await visit.replies.requests.isEmpty)
    try #require(node(show)?.press() == true)
    await phoneEventually("a held query") { await visit.replies.requests.count == 1 }
    try await visit.replies.release(cut: true)
    await phoneEventually("incomplete report refused") { node("usage.turns.family.error." + lead) != nil }
    #expect(node(total + lead) == nil)
    try #require(node(show)?.press() == true)
    await phoneEventually("one explicit retry") { await visit.replies.requests.count == 2 }
    try await visit.replies.release()
    await phoneEventually("nested usage") { node(total + visit.chats[2].chatID) != nil }
    for (index, chat) in visit.chats.prefix(3).enumerated() {
        let row = try #require(node(total + chat.chatID))
        let value: (() -> Any?)? = row.object.accessibilityValue
        let name = row.object.accessibilityLabel?() ?? ""
        let label = name.isEmpty ? (value?() as? String ?? "") : name
        #expect(label.contains(WorkspaceSpend.reportedDollars(Double(index + 1))))
        #expect(label.contains("\((index + 1) * 10) reported tokens"))
    }
    #expect(node(total + visit.chats[3].chatID) == nil)
    try await visit.advanceNestedSession()
    await phoneEventually("retired displayed family") { node(total + lead) == nil }
    #expect(await visit.replies.requests.count == 2)
}
#endif
