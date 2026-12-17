import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private struct A4439Pair {
    let model: PhoneModel
    let home: PhoneTestHost
    let office: PhoneTestHost

    init(in folder: PhoneTempFolder) async throws {
        let first = PhoneTestHost(), second = PhoneTestHost()
        let keys = MemoryDeviceKeys()
        var records: [HostRecord] = []
        for (record, host, port) in [("home", first, 7433), ("office", second, 7434)] {
            var snapshot = phoneSnapshot(lastSeq: record == "home" ? 7 : 3)
            snapshot.projects[0].kind = .git
            snapshot.workspaces[0].createdMs = 1
            snapshot.chats[0].createdMs = 2
            await host.set(snapshot: snapshot)
            var session = phoneSession(seq: snapshot.chats[0].lastSeq)
            session.chat = snapshot.chats[0]
            await host.set(session: session, for: "chat-1")
            let url = try #require(URL(string: "ws://127.0.0.1:\(port)/v1/socket"))
            records.append(try await pairedRecord(id: record, name: record, url: url, host: host, keys: keys))
        }
        try folder.records.save(records)
        home = first
        office = second
        model = PhoneModel(
            records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
            colorFor: { _ in "#4ade80" }, build: "test",
            makeDialer: { PhoneTestDialer(host: $0.port == 7434 ? second : first, url: $0) },
            hasTailnet: { true }, timing: phoneTestTiming)
        model.start()
        await phoneEventually("Both paired Macs have current snapshots") {
            model.hosts.count == 2 && model.hosts.allSatisfy { $0.state == .ready && !$0.catchingUp }
        }
    }

    func watch(_ id: String) async {
        model.watchChat("chat-1", on: id)
        await phoneEventually("The session on \(id) caught up") {
            model.chatRecordID == id && !model.chatCatchingUp && model.chat?.state.chat.chatID == "chat-1"
        }
    }

    func row(_ id: String) -> PhoneDrawerRow? {
        PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date()).first { $0.recordID == id }
    }

    func current(_ id: String) throws -> PhoneHost {
        try #require(model.hosts.first { $0.id == id })
    }

    func facts(_ record: String, chatID: String = "chat-1") -> PhoneChatFacts? {
        guard let host = model.hosts.first(where: { $0.id == record }),
              let chat = host.work.chats.first(where: { $0.chatID == chatID }) else { return nil }
        return host.facts(for: chat, fallback: model.chatFacts)
    }

    func approval(_ id: String) -> String? {
        let needs = NeedsYouValues.of(hosts: model.hosts, facts: model.chatFacts, answers: NeedsYouAnswerState(), now: Date())
        return needs.asks.first { $0.recordID == id }?.line
    }
}

@MainActor @Test(arguments: ["home", "office"])
func a4439_matchingChatIDsKeepIndependentReadsAndFailures(_ first: String) async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let pair = try await A4439Pair(in: folder)
    let model = pair.model
    let second = first == "home" ? "office" : "home"
    let watched = first == "home" ? pair.home : pair.office
    let other = first == "home" ? pair.office : pair.home
    await pair.watch(first)
    #expect(pair.row(first)?.chats.first?.state == .idle)
    #expect(pair.row(second)?.chats.first?.state == .unread)
    #expect(model.chatFacts["chat-1"] == nil)
    let sequence = try #require(model.chat?.state.lastSeq)
    for event in phoneTurn("first", from: sequence + 1, status: .failed) {
        try await watched.pushSessionEvent(event, chat: "chat-1")
    }
    await phoneEventually("Only the watched tab failed") {
        pair.row(first)?.workspace.state == .failed && pair.row(second)?.workspace.state == .unread
    }
    #expect(PhoneRoot.chatValues(of: model, recordID: first, workspaceID: "ws-1")?.tabs.first?.state == .failed)
    await pair.watch(second)
    #expect(pair.row(first)?.chats.first?.state == .failed)
    #expect(pair.row(second)?.chats.first?.state == .idle)
    #expect(model.chatFacts["chat-1"] == nil)
    for host in model.hosts {
        let chat = try #require(host.work.chats.first)
        let thread = PhoneRoot.chiefThreadRow(chat, in: host.work, facts: model.chatFacts, now: Date(), on: host)
        #expect(thread.state == (host.id == first ? .failed : .idle))
    }
    model.unwatchChat()
    let host = try pair.current(second)
    var later = try #require(host.work.chats.first)
    later.lastSeq += 1
    try await other.pushHostEvent(.with { $0.chatUpserted = later })
    await phoneEventually("A later reply stays unread on its own Mac") {
        pair.row(second)?.chats.first?.unread?.lastSeq == later.lastSeq
    }
    try await watched.pushHostEvent(.with { $0.chatRemoved.id = "chat-1" })
    await phoneEventually("Removing the first copy keeps the other cursor") {
        model.chatFacts["chat-1"]?.seenSeq == later.lastSeq - 1 && pair.row(first)?.chats.isEmpty == true
    }
    #expect(pair.row(second)?.workspace.state == .unread)
    await model.stop()
}

@MainActor @Test func a4439_approvalToolsStayOnTheirRecordIncludingAfterReconnect() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let pair = try await A4439Pair(in: folder)
    let model = pair.model
    for (id, host, tool) in [("home", pair.home, "Read"), ("office", pair.office, "Edit")] {
        let current = try pair.current(id)
        var chat = try #require(current.work.chats.first)
        chat.pendingApprovals = 1
        try await host.pushHostEvent(.with { $0.chatUpserted = chat })
        await phoneEventually("Unwatched approval has no borrowed tool") { pair.approval(id) == "1 approval waits" }
        await pair.watch(id)
        try await host.pushSessionEvent(phoneApproval("request", tool: tool, seq: chat.lastSeq + 1), chat: chat.chatID)
        await phoneEventually("The session identifies the tool on \(id)") { pair.approval(id) == "Approve or deny: \(tool)" }
    }
    model.unwatchChat()
    let home = try pair.current("home")
    await pair.home.hold("host")
    model.add(home.record)
    #expect(pair.approval("office") == "Approve or deny: Edit")
    var snapshot = phoneSnapshot(lastSeq: 8)
    snapshot.projects = home.work.projects
    snapshot.workspaces = home.work.workspaces
    snapshot.chats = home.work.chats
    await pair.home.set(snapshot: snapshot)
    try await pair.home.release("host")
    await phoneEventually("A fresh snapshot on the same pairing retains its own tool") {
        pair.row("home")?.workspace.detail == "Approve or deny: Read"
    }
    #expect(pair.approval("home") == "Approve or deny: Read")
    #expect(pair.row("office")?.workspace.detail == "Approve or deny: Edit")
    await model.stop()
}

@MainActor @Test(arguments: [false, true])
func a4439_firstSessionCanArriveBeforeTheHostListsTheChat(_ replaced: Bool) async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let pair = try await A4439Pair(in: folder)
    let model = pair.model
    let id = "new"
    var reset = phoneSession(chat: id, seq: 1)
    reset.chat.createdMs = 4
    reset.chat.lastSeq = 1
    reset.chat.agent = "codex"
    await pair.home.set(session: reset, for: id)
    try await pair.office.pushHostEvent(.with { $0.chatUpserted = reset.chat })
    func state(_ mac: String) -> PhoneAgentState? {
        pair.row(mac)?.chats.first { $0.id == id }?.state
    }
    await phoneEventually("Only the other Mac has published this ID") { state("office") == .unread }
    model.watchChat(id, on: "home")
    await phoneEventually("The new chat reset precedes its host row") {
        model.chat?.state.lastSeq == 1 && !model.chatCatchingUp
    }
    #expect(state("home") == nil)
    try await pair.home.pushSessionEvent(phoneApproval("first", tool: "Read", seq: 2), chat: id)
    await phoneEventually("An event before the listing") { model.chat?.state.lastSeq == 2 }
    var listed = reset.chat
    listed.lastSeq = 2
    if replaced { listed.nativeSessionID = "other" }
    try await pair.home.pushHostEvent(.with { $0.chatUpserted = listed })
    await phoneEventually("Only the exact chat inherits its watch") {
        state("home") == (replaced ? .unread : .idle)
    }
    #expect(state("office") == .unread)
    #expect(pair.facts("home", chatID: id)?.approvalTool == (replaced ? nil : "Read"))
    #expect(pair.facts("office", chatID: id) == nil)
    for event in phoneTurn("next", from: 3, status: .failed) {
        try await pair.home.pushSessionEvent(event, chat: id)
    }
    await phoneEventually("A completion follows the listing") { model.chat?.state.lastSeq == 4 }
    #expect(state("home") == (replaced ? .unread : .failed))
    #expect(state("office") == .unread)
    let key = PhoneChatRef(recordID: "home", chatID: id)
    #expect((model.dashboardFailures[key] == nil) == replaced)
    await model.stop()
}

@MainActor @Test(arguments: ["chat", "workspace", "removed", "native", "parent", "agent"])
func a4439_replacementOrRemovalRejectsLateEventsFromTheOldWatch(_ change: String) async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let pair = try await A4439Pair(in: folder)
    let model = pair.model
    await pair.watch("office")
    await pair.watch("home")
    let home = try pair.current("home")
    let event: BNHostEvent
    switch change {
    case "chat", "native", "parent", "agent":
        var replacement = try #require(home.work.chats.first)
        switch change {
        case "native": replacement.nativeSessionID = "replacement"
        case "parent": replacement.parentChatID = "replacement"
        case "agent": replacement.agent = "replacement"
        default: replacement.createdMs += 1
        }
        event = .with { $0.chatUpserted = replacement }
    case "workspace":
        var replacement = try #require(home.work.workspaces.first)
        replacement.createdMs += 1
        event = .with { $0.workspaceUpserted = replacement }
    default:
        event = .with { $0.chatRemoved.id = "chat-1" }
    }
    try await pair.home.pushHostEvent(event)
    await phoneEventually("Only the office cursor still exists") {
        pair.facts("home") == nil && pair.facts("office")?.seenSeq == 3
    }
    try await pair.home.pushSessionEvent(phoneApproval("late", tool: "Edit", seq: 8), chat: "chat-1")
    await phoneEventually("The old watch delivered the late frame") { model.chat?.state.lastSeq == 8 }
    for frame in phoneTurn("old", from: 9, status: .failed) {
        try await pair.home.pushSessionEvent(frame, chat: "chat-1")
    }
    await phoneEventually("The stale completion reached the old stream") { model.chat?.state.lastSeq == 10 }
    #expect(model.dashboardFailures[PhoneChatRef(recordID: "home", chatID: "chat-1")] == nil)
    #expect(pair.facts("home") == nil)
    #expect(pair.facts("office") == PhoneChatFacts(seenSeq: 3, lastTurnFailed: false, approvalTool: ""))
    if change == "removed" { #expect(model.chatFacts["chat-1"] == pair.facts("office")) }
    #expect(pair.row("office")?.chats.first?.state == .idle)
    if change != "removed" { #expect(pair.row("home")?.chats.first?.state == .unread) }
    await model.stop()
}
