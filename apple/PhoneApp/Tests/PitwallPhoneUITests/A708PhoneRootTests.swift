import Foundation
import SwiftUI
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

#if os(macOS)
import AppKit
#endif

// Acceptance tests of card A708: the workspaces and the routing (CONTRACTS-7.md
// 9.1, 9.3, 5.3, section 10). The values of the screens are built from plain
// `PhoneHost` and `PhoneChatFacts` values, so most tests need no connection.
// They run bodies of A707, A709, A721 and A715 (built before) and of A708
// only. Each test first calls a function of A708, so before the card it
// stops at `notBuilt("A708")`.

private let a708_now = Date(timeIntervalSince1970: 1_800_000_000)

private func a708_chat(_ id: String, workspace: String, lastSeq: UInt64 = 0, pending: UInt32 = 0, activeAgo: Double = 120) -> PWChat {
    var chat = PWChat()
    chat.chatID = id
    chat.workspaceID = workspace
    chat.title = "Chat \(id)"
    chat.state = .idle
    chat.lastSeq = lastSeq
    chat.pendingApprovals = pending
    chat.activeMs = UInt64((a708_now.timeIntervalSince1970 - activeAgo) * 1000)
    return chat
}

/// A snapshot of one organization, one project, and one ready workspace for each chat.
private func a708_snapshot(_ chats: [PWChat]) -> PWHostSnapshot {
    var snapshot = PWHostSnapshot()
    var organization = PWOrganization()
    organization.organizationID = "org-1"
    organization.name = "Personal"
    snapshot.organizations = [organization]
    var project = PWProject()
    project.projectID = "proj-1"
    project.name = "pitwall"
    snapshot.projects = [project]
    snapshot.workspaces = chats.map { chat in
        var space = PWWorkspace()
        space.workspaceID = chat.workspaceID
        space.projectID = project.projectID
        space.name = "Workspace \(chat.workspaceID)"
        space.branch = "bern/\(chat.workspaceID)"
        space.state = .ready
        return space
    }
    snapshot.chats = chats
    return snapshot
}

/// A host as the model holds it after the reset of `snapshot`.
private func a708_host(
    _ id: String, name: String, color: String = "#4ade80", snapshot: PWHostSnapshot = phoneSnapshot(), row: HostRow? = nil,
    catchingUp: Bool = false
) throws -> PhoneHost {
    let url = try #require(URL(string: "ws://100.64.0.1:7433/v1/socket"))
    let record = HostRecord(id: id, name: name, shortName: String(name.prefix(8)), colorHex: color, endpoint: .webSocket(url: url), deviceID: "d-\(id)")
    var reset = PWHostMessage()
    reset.resumeReset.handle = 1
    reset.resumeReset.host.snapshot = snapshot
    var host = HostState()
    _ = HostStore.reduce(&host, reset)
    var work = WorkState()
    _ = WorkStore.reduce(&work, reset)
    return PhoneHost(record: record, state: row == nil ? .ready : .connecting, row: row, host: host, work: work, catchingUp: catchingUp)
}

/// What the workspaces asked, in order.
@MainActor
final class A708Calls {
    private(set) var tries: [String] = []
    private(set) var pairAgains: [String] = []
    var actions: WorkspacesActions {
        WorkspacesActions(open: { _ in }, tryAgain: { self.tries.append($0) }, pairAgain: { self.pairAgains.append($0) }, openSettings: {})
    }
}

@MainActor @Test func a708_workspacesFromStores() throws {
    let snapshot = a708_snapshot([
        a708_chat("chat-a", workspace: "ws-a", lastSeq: 5, activeAgo: 120),
        a708_chat("chat-b", workspace: "ws-b", lastSeq: 2, pending: 1),
        a708_chat("chat-c", workspace: "ws-c", lastSeq: 7),
        a708_chat("chat-d", workspace: "ws-d", lastSeq: 3),
    ])
    let home = try a708_host("rec-home", name: "Home Mac", snapshot: snapshot)
    let facts = [
        // Watched in this run: the last turn failed.
        "chat-a": PhoneChatFacts(seenSeq: 5, lastTurnFailed: true, approvalTool: ""),
        // Watched and read to its end.
        "chat-c": PhoneChatFacts(seenSeq: 7, lastTurnFailed: false, approvalTool: ""),
    ]
    let values = PhoneRoot.workspacesValues(hosts: [home], facts: facts, notificationsOff: false, now: a708_now)
    let rows = Dictionary(uniqueKeysWithValues: values.workspaces.map { ($0.id, $0) })
    #expect(rows["ws-a"]?.state == .failed, "a watched chat whose last turn failed")
    #expect(rows["ws-b"]?.state == .needsYou, "not watched in this run, with a pending approval")
    #expect(rows["ws-b"]?.detail == "Needs you")
    #expect(rows["ws-c"]?.state == .idle, "read up to its last event")
    #expect(rows["ws-d"]?.state == .unread)
    #expect(rows["ws-a"]?.ageSeconds == 120, "the age of the newest activity at now")
    #expect(rows["ws-a"]?.name == "Workspace ws-a")
    #expect(rows["ws-a"]?.branch == "bern/ws-a")
    #expect(values.workspaces.allSatisfy { $0.machine.name == "Home Mac" })
    #expect(values.organization == "Personal")
    #expect(values.host.name == "Home Mac")
    #expect(values.catchingUp == false)
    #expect(values.hostRows.isEmpty)
    #expect(PhoneRoot.workspacesValues(hosts: [home], facts: facts, notificationsOff: true, now: a708_now).notificationsOff)

    // A chat that was not watched never shows "failed".
    let unwatched = PhoneRoot.workspacesValues(hosts: [home], facts: [:], notificationsOff: false, now: a708_now)
    #expect(unwatched.workspaces.allSatisfy { $0.state != .failed })
}

@MainActor @Test func a708_noRecordOpensPairing() throws {
    #expect(PhoneRoot.screen(hosts: [], pairingState: nil, flowOpen: false) == .pairing, "no record: the first screen of 5.2")
    let home = try a708_host("rec-home", name: "Home Mac")
    #expect(PhoneRoot.screen(hosts: [home], pairingState: nil, flowOpen: false) == .workspaces)
    #expect(PhoneRoot.screen(hosts: [home], pairingState: .waiting, flowOpen: false) == .pairing, "a request that runs shows its screen")
}

@MainActor @Test func a708_openURLOpensLinkScreen() throws {
    let flow = PairingFlow(phoneName: "Marc's iPhone", actions: A709Calls().actions)
    let home = try a708_host("rec-home", name: "Home Mac")
    PhoneRoot.open(try #require(URL(string: a709_link)), flow: flow)
    #expect(flow.stage == .confirmLink(PairLink(host: "100.64.0.1", port: 7433, name: "home-mac", code: "K7QDM2XR9FTP")))
    #expect(PhoneRoot.screen(hosts: [home], pairingState: nil, flowOpen: flow.isOpen) == .pairing, "a record exists and a link arrives")
}

@MainActor @Test func a708_pairAgainOpensPairing() throws {
    let home = try a708_host("rec-home", name: "Home Mac", row: .revoked)
    let flow = PairingFlow(phoneName: "Marc's iPhone", actions: A709Calls().actions)
    #expect(PhoneRoot.screen(hosts: [home], pairingState: nil, flowOpen: flow.isOpen) == .workspaces)
    flow.pairAgain(home.record)
    #expect(PhoneRoot.screen(hosts: [home], pairingState: nil, flowOpen: flow.isOpen) == .pairing, "Pair again before a request exists")
}
@MainActor @Test func a708_pairedHostRows() throws {
    let hosts = [
        try a708_host("rec-a", name: "Home Mac", row: .unreachable), try a708_host("rec-b", name: "Work Mac"),
        try a708_host("rec-c", name: "Studio", row: .revoked),
    ]
    let values = PhoneRoot.workspacesValues(hosts: hosts, facts: [:], notificationsOff: false, now: a708_now)
    #expect(values.hostRows == [
        PairedHostRow(recordID: "rec-a", name: "Home Mac", row: .unreachable), PairedHostRow(recordID: "rec-c", name: "Studio", row: .revoked),
    ])
    let calls = A708Calls()
    PairedHostRowView(row: values.hostRows[0], actions: calls.actions).tap("Try again")
    PairedHostRowView(row: values.hostRows[1], actions: calls.actions).tap("Pair again")
    PairedHostRowView(row: values.hostRows[1], actions: calls.actions).tap("Try again")
    #expect(calls.tries == ["rec-a"], "row 22 has no Try again")
    #expect(calls.pairAgains == ["rec-c"])
    #if os(macOS)
    expectThemePicture(try phonePicture(PairedHostRowView(row: values.hostRows[0], actions: .none)), "row 19 of a paired host", colors: 4)
    #endif
}

@MainActor @Test func a708_catchingUpBar() throws {
    let behind = try a708_host("rec-home", name: "Home Mac", catchingUp: true)
    let current = try a708_host("rec-work", name: "Work Mac")
    #expect(PhoneRoot.workspacesValues(hosts: [current, behind], facts: [:], notificationsOff: false, now: a708_now).catchingUp)
    #expect(PhoneRoot.workspacesValues(hosts: [current], facts: [:], notificationsOff: false, now: a708_now).catchingUp == false)
}

@Test func a708_nextFreeColor() throws {
    #expect(PhoneTheme.nextFreeColor([]) == "#4ade80")
    let home = try a708_host("a", name: "Home Mac", color: "#4ADE80").record
    let work = try a708_host("b", name: "Work Mac", color: "#f59e0b").record
    let mini = try a708_host("c", name: "Mac mini", color: "#60a5fa").record
    #expect(PhoneTheme.nextFreeColor([home]) == "#f59e0b")
    #expect(PhoneTheme.nextFreeColor([work]) == "#4ade80")
    #expect(PhoneTheme.nextFreeColor([home, work]) == "#60a5fa")
    #expect(PhoneTheme.nextFreeColor([home, work, mini]) == "#4ade80", "all taken: the first")
}

@MainActor @Test func a708_fixtureArgumentShowsSample() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let model = try PhoneRoot.model(for: .fixture, folder: temp.folder, life: FakeLife(), names: FakeName())
    #expect(PhoneRoot.start(for: ["Pitwall", "--fixture"]) == .fixture)
    #expect(PhoneRoot.start(for: ["Pitwall"]) == .live, "the product starts live")
    #expect(PhoneRoot.start(for: ["Pitwall", "--screen", "chat"]) == .sample, "a picture: no connection, no fixture")
    #expect(PhoneRoot.start(for: ["Pitwall", "--fixture"], readsArguments: false) == .live, "a release build for a phone starts live")
    model.start()
    await phoneEventually("the fixture is ready") { model.hosts.first?.state == .ready && !(model.hosts.first?.work.workspaces.isEmpty ?? true) }
    let values = PhoneRoot.workspacesValues(hosts: model.hosts, facts: model.chatFacts, notificationsOff: false, now: Date())
    // What the fixture shows (`FixtureDialer`): every workspace of the
    // sample, on the one host Home Mac, with the state of the sample, but
    // "failed", which only a watched chat shows (9.1).
    let expected = PhoneSample.workspaces.map { sample in
        (sample.id, sample.name, sample.branch, sample.state == .failed ? PhoneAgentState.idle : sample.state)
    }.sorted { $0.0 < $1.0 }
    let shown = values.workspaces.map { ($0.id, $0.name, $0.branch, $0.state) }.sorted { $0.0 < $1.0 }
    #expect(shown.map(\.0) == expected.map(\.0))
    #expect(shown.map(\.1) == expected.map(\.1))
    #expect(shown.map(\.2) == expected.map(\.2))
    #expect(shown.map(\.3) == expected.map(\.3))
    #expect(values.workspaces.allSatisfy { $0.machine.name == "Home Mac" && $0.machine.shortName == "Home" }, "the machine of the one record")
    #expect(values.organization == PhoneSample.organization)
    #expect(PhoneRoot.screen(hosts: model.hosts, pairingState: model.pairingState, flowOpen: false) == .workspaces)
    await model.stop()
}

#if os(macOS)
@MainActor @Test func a708_pictureOfWorkspacesWithBars() throws {
    var values = WorkspacesValues.sample
    values.catchingUp = true
    values.notificationsOff = true
    values.hostRows = [PairedHostRow(recordID: "rec-a", name: "Work Mac", row: .unverified)]
    expectThemePicture(try phonePicture(WorkspacesScreen(values: values, actions: .none)), "the workspaces with their bars", colors: 40)
}
#endif

@MainActor @Test func a708_accountLine() throws {
    var snapshot = a708_snapshot([a708_chat("chat-a", workspace: "ws-a")])
    var account = PWAgentAccount()
    account.accountID = "acc-b"
    account.agent = "claude"
    account.name = "Claude b"
    snapshot.organizations[0].accounts = [account]
    let home = try a708_host("rec-home", name: "Home Mac", snapshot: snapshot)
    #expect(PhoneRoot.workspacesValues(hosts: [home], facts: [:], notificationsOff: false, now: a708_now).account == "Claude b")
    let none = try a708_host("rec-home", name: "Home Mac", snapshot: a708_snapshot([a708_chat("chat-a", workspace: "ws-a")]))
    #expect(PhoneRoot.workspacesValues(hosts: [none], facts: [:], notificationsOff: false, now: a708_now).account == nil, "no line")
    #expect(WorkspacesValues.sample.account == PhoneSample.account, "the sample keeps its text")
}

/// A model of one record of `host` with the chat `chat-1` (and `chat-2`) in `ws-1`.
@MainActor
private func a708_model(_ host: PhoneTestHost) async throws -> (PhoneModel, HostRecord, PhoneTempFolder) {
    let folder = try PhoneTempFolder().make()
    var snapshot = phoneSnapshot()
    var second = snapshot.chats[0]
    second.chatID = "chat-2"
    snapshot.chats.append(second)
    await host.set(snapshot: snapshot)
    await host.set(session: phoneSession(seq: 10), for: "chat-1")
    await host.set(session: phoneSession(chat: "chat-2"), for: "chat-2")
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    return (phoneModel(folder, host: host, keys: keys), record, folder)
}

@MainActor @Test func a708_chatValuesFromTheModel() async throws {
    let host = PhoneTestHost()
    let (model, record, folder) = try await a708_model(host)
    defer { folder.remove() }
    #expect(PhoneRoot.chatValues(of: model, workspaceID: "ws-1") == nil, "no chat watched")
    model.start()
    await phoneEventually("ready") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    await host.hold("session:chat-1")
    model.watchChat("chat-1", on: record.id)
    await phoneEventually("catchingUp from the model") { PhoneRoot.chatValues(of: model, workspaceID: "ws-1")?.catchingUp == true }
    try await host.release("session:chat-1")
    await phoneEventually("current") { PhoneRoot.chatValues(of: model, workspaceID: "ws-1")?.catchingUp == false }
    let values = try #require(PhoneRoot.chatValues(of: model, workspaceID: "ws-1"))
    #expect(values.chatID == "chat-1")
    #expect(values.hasOlder, "the reset at 10 has older events")
    #expect(values.running == false)
    #expect(values.tabs.map(\.id) == ["chat-1", "chat-2"])
    #expect(values.tabs.first { $0.selected }?.id == "chat-1")
    #expect(values.workspace.id == "ws-1")
    await model.stop()
}

@MainActor @Test func a708_chatActionsReachTheModel() async throws {
    let host = PhoneTestHost()
    let (model, record, folder) = try await a708_model(host)
    defer { folder.remove() }
    let actions = PhoneRoot.chatActions(of: model, back: {}, openTerminal: {})
    model.start()
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    model.watchChat("chat-1", on: record.id)
    await phoneEventually("current") { model.chat?.state.chat.chatID == "chat-1" && !model.chatCatchingUp }
    try await actions.send("hello")
    actions.stop()
    actions.answer("chat-1", "req-1", .allowOnce, "c-1")
    actions.loadOlder()
    await phoneEventually("send_prompt, interrupt_chat, answer_approval and read_events") {
        let commands = await host.commands
        return commands.contains { if case .sendPrompt = $0 { true } else { false } }
            && commands.contains { if case .interruptChat = $0 { true } else { false } }
            && commands.contains { if case .answerApproval(let a) = $0 { a.choiceID == "c-1" } else { false } }
            && commands.contains { if case .readEvents(let r) = $0 { r.chatID == "chat-1" } else { false } }
    }
    actions.selectChat("chat-2")
    await phoneEventually("the other chat") { model.chat?.chatID == "chat-2" }
    await phoneEventually("subscribed") { await host.activeStreams().contains("session:chat-2") }
    await model.stop()
}

@MainActor @Test func a708_pairingActionsReachTheModel() async throws {
    let host = PhoneTestHost()
    await host.openOffer(code: "K7QDM2XR9FTP")
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    let model = phoneModel(folder, host: host, keys: keys)
    let actions = PhoneRoot.pairingActions(of: model)
    model.start()
    try actions.pair(PairingAsk(
        code: "K7QDM2XR9FTP", phoneName: "Marc's iPhone", shownName: "home-mac", host: "127.0.0.1", port: 7433, pairAgainRecordID: nil))
    #expect(model.pairingRequest != nil)
    await phoneEventually("the request waits") { model.pairingState == PairingState.waiting }
    try await host.answerPair(.denied)
    await phoneEventually("row 8") { model.pairingState == PairingState.row(.denied) }
    actions.done()
    #expect(model.pairingState == nil, "done ends the pairing in the model")
    let record = try await pairedRecord(host: host, keys: keys)
    actions.paired(record)
    await phoneEventually("paired adds the record") { model.hosts.map(\.record.id) == [record.id] }
    await model.stop()
}

/// The approval block of `requestID` in the values of the chat of `ws-1`.
@MainActor
private func a708_approval(_ model: PhoneModel, _ requestID: String) -> PhoneApproval? {
    PhoneRoot.chatValues(of: model, workspaceID: "ws-1")?.blocks.lazy.compactMap { entry -> PhoneApproval? in
        if case .approval(let approval) = entry.block, approval.request?.requestID == requestID { approval } else { nil }
    }.first
}

@MainActor @Test func a708_answerStateReachesChatValues() async throws {
    let host = PhoneTestHost()
    let (model, record, folder) = try await a708_model(host)
    defer { folder.remove() }
    var session = phoneSession(seq: 2)
    session.pendingApprovals = [phoneApproval("req-1", tool: "Bash", seq: 1), phoneApproval("req-2", tool: "Bash", seq: 2)]
    await host.set(session: session, for: "chat-1")
    let actions = PhoneRoot.chatActions(of: model, back: {}, openTerminal: {})
    model.start()
    await phoneEventually("ready") { model.hosts.first?.state == .ready }
    model.watchChat("chat-1", on: record.id)
    await phoneEventually("the two approvals") { a708_approval(model, "req-1") != nil && a708_approval(model, "req-2") != nil }
    #expect(a708_approval(model, "req-1")?.answering == nil)
    #expect(a708_approval(model, "req-1")?.answerFailed == false)
    actions.answer("chat-1", "req-1", .allowOnce, "")
    #expect(a708_approval(model, "req-1")?.answering == PhoneApprovalAnswer(decision: .allowOnce, choiceID: ""))
    #expect(a708_approval(model, "req-2")?.answering == nil, "only the approval answered")
    // A command that fails at once: its frame is larger than a message may be.
    actions.answer("chat-1", "req-2", .deny, String(repeating: "x", count: Limits.maxMessageFrame + 1))
    await phoneEventually("the failure reaches the values") {
        a708_approval(model, "req-2")?.answerFailed == true && a708_approval(model, "req-2")?.answering == nil
    }
    await model.stop()
}
