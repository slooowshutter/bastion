import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

// Tests of card A708 for what the acceptance tests do not reach: each branch
// that refuses, and each limit at its limit and one past it.

private let x_now = Date(timeIntervalSince1970: 1_800_000_000)

private func x_chat(_ id: String, workspace: String, title: String = "Fix", activeAgo: Double = 10, state: BNSessionState = .idle) -> BNChat {
    var chat = BNChat()
    chat.chatID = id
    chat.workspaceID = workspace
    chat.title = title
    chat.state = state
    chat.activeMs = UInt64((x_now.timeIntervalSince1970 - activeAgo) * 1000)
    return chat
}

private func x_host(
    chats: [BNChat], workspaceState: BNWorkspaceState = .ready, row: HostRow? = nil, catchingUp: Bool = false,
    colorHex: String = "#4ade80"
) throws -> PhoneHost {
    var snapshot = BNHostSnapshot()
    var project = BNProject()
    project.projectID = "p"
    snapshot.projects = [project]
    var space = BNWorkspace()
    space.workspaceID = "ws"
    space.projectID = "p"
    space.name = "Name"
    space.state = workspaceState
    snapshot.workspaces = [space]
    snapshot.chats = chats
    var reset = BNHostMessage()
    reset.resumeReset.handle = 1
    reset.resumeReset.host.snapshot = snapshot
    var host = HostState()
    _ = HostStore.reduce(&host, reset)
    var work = WorkState()
    _ = WorkStore.reduce(&work, reset)
    let url = try #require(URL(string: "ws://100.64.0.1:7433/v1/socket"))
    let record = HostRecord(id: "r", name: "Home Mac", shortName: "Home", colorHex: colorHex, endpoint: .webSocket(url: url), deviceID: "d")
    return PhoneHost(record: record, state: .ready, row: row, host: host, work: work, catchingUp: catchingUp)
}

private func x_values(_ host: PhoneHost, facts: [String: PhoneChatFacts] = [:]) -> WorkspacesValues {
    PhoneRoot.workspacesValues(hosts: [host], facts: facts, notificationsOff: false, now: x_now)
}

@MainActor @Test func a708_colorFromHex() {
    #expect(PhoneTheme.color(hex: "#4ade80") == PhoneTheme.Machine.home)
    #expect(PhoneTheme.color(hex: "4ade80") == PhoneTheme.Color.mute, "no #")
    #expect(PhoneTheme.color(hex: "#4ade8") == PhoneTheme.Color.mute, "five digits")
    #expect(PhoneTheme.color(hex: "#4ade800") == PhoneTheme.Color.mute, "seven digits")
    #expect(PhoneTheme.color(hex: "#gggggg") == PhoneTheme.Color.mute, "not hex")
    #expect(PhoneTheme.color(hex: "") == PhoneTheme.Color.mute)
}

@MainActor @Test func a708_screenRouting() throws {
    let host = try x_host(chats: [])
    #expect(PhoneRoot.screen(hosts: [host], pairingState: nil, flowOpen: false) == .workspaces)
    #expect(PhoneRoot.screen(hosts: [host], pairingState: nil, flowOpen: true) == .pairing)
    #expect(PhoneRoot.screen(hosts: [], pairingState: nil, flowOpen: true) == .pairing)
    #expect(PhoneRoot.screen(hosts: [host], pairingState: .canceled, flowOpen: false) == .pairing, "a state of the request shows its screen")
}

@MainActor @Test func a708_rowsReplaceTheBarOfTheirHost() throws {
    let behind = try x_host(chats: [], row: .noTailnet, catchingUp: true)
    #expect(x_values(behind).catchingUp == false, "row 2 shows, not the bar")
    #expect(x_values(behind).hostRows.map(\.row) == [.noTailnet])
    let quiet = try x_host(chats: [], catchingUp: true)
    #expect(x_values(quiet).catchingUp)
}

@MainActor @Test func a708_aBadColorGivesMuteAndNoHostGivesNoName() throws {
    let host = try x_host(chats: [], colorHex: "nope")
    #expect(x_values(host).host.color == PhoneTheme.Color.mute)
    #expect(PhoneRoot.workspacesValues(hosts: [], facts: [:], notificationsOff: false, now: x_now).workspaces.isEmpty)
}

@MainActor @Test func a708_aSecondLinkIsIgnored() throws {
    let flow = PairingFlow(phoneName: "Marc's iPhone", actions: A709Calls().actions)
    PhoneRoot.open(try #require(URL(string: a709_link)), flow: flow)
    let shown = flow.stage
    let other = try #require(URL(string: "bastion://pair?v=1&host=100.64.0.2&port=7433&name=other&code=K7QDM2XR9FTP"))
    PhoneRoot.open(other, flow: flow)
    #expect(flow.stage == shown, "the first stays until the owner answers it")
    let broken = PairingFlow(phoneName: "Marc's iPhone", actions: A709Calls().actions)
    PhoneRoot.open(try #require(URL(string: "bastion://nothing")), flow: broken)
    #expect(broken.stage == .row(18), "a link that is not a pair link shows its row")
}

@MainActor @Test func a708_hostRowButtonsOfEveryRow() {
    for row in HostRow.allCases {
        let calls = A708Calls()
        let view = PairedHostRowView(row: PairedHostRow(recordID: "r", name: "Home Mac", row: row), actions: calls.actions)
        view.tap("Try again")
        view.tap("Pair again")
        view.tap("Open Settings")
        view.tap("")
        let titles = PairingTexts.hostButtons(row)
        #expect(calls.tries == (titles.contains("Try again") ? ["r"] : []), "row \(row.rawValue)")
        #expect(calls.pairAgains == (titles.contains("Pair again") ? ["r"] : []), "row \(row.rawValue)")
    }
    #expect(PairedHostRowView.identifier("Try again") == "tryAgain")
    #expect(PairedHostRowView.identifier("Pair again") == "pairAgain")
}

@MainActor @Test func a708_chatBlocks() throws {
    let machine = PhoneMachine.home
    var request = BNApprovalRequested()
    request.requestID = "req"
    request.toolName = "Bash"
    let approval = ApprovalRow(
        id: "approval-req", gapAbove: .block, requestID: "req", itemID: "i",
        summary: ApprovalSummary(title: "Run a command", box: "ls", boxIsCommand: true, body: "more", detail: nil), isFirst: true)
    let tools = ToolsRow(
        id: "t", gapAbove: .block, lines: [], title: "Ran ls", failed: 0, running: true)
    let end = TurnEndRow(id: "turn-1", gapAbove: .message, model: "Opus 5.5", time: "2:15 PM", duration: "", status: "Stopped", isError: false)
    let working = WorkingRow(id: "working", gapAbove: .message, text: "Working")
    var state = ChatState()
    state.approvals = [ChatApproval(itemID: "i", request: request)]
    let key = PhoneApprovalKey(chatID: "chat", requestID: "req")
    let answer = PhoneApprovalAnswer(decision: .allowOnce, choiceID: "")
    let blocks = PhoneRoot.chatBlocks(
        [.tools(tools), .approval(approval), .turnEnd(end), .working(working)], state: state, chatID: "chat", machine: machine,
        answers: [key: answer], failed: [key])
    #expect(blocks.map(\.id) == ["t", "approval-req", "turn-1"], "the working row draws nothing")
    #expect(blocks[0].block == .tool(title: "Ran ls", status: "running"))
    #expect(blocks[2].block == .turnEnd(["Opus 5.5", "2:15 PM", "Stopped"]), "an empty part is left out")
    guard case .approval(let card) = blocks[1].block else {
        Issue.record("an approval block")
        return
    }
    #expect(card.request?.requestID == "req")
    #expect(card.command == "ls\nmore")
    #expect(card.detail == "Run a command")
    #expect(card.answering == answer)
    #expect(card.answerFailed)
}

@MainActor @Test func a708_modelOfASampleStartThrows() throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    #expect(throws: (any Error).self) { _ = try PhoneRoot.model(for: .sample, folder: temp.folder, life: FakeLife(), names: FakeName()) }
}

@MainActor @Test func a708_liveModelPreparesItsFolder() throws {
    let temp = PhoneTempFolder()
    defer { temp.remove() }
    #expect(FileManager.default.fileExists(atPath: temp.url.path) == false)
    _ = try PhoneRoot.model(for: .live, folder: temp.folder, life: FakeLife(), names: FakeName())
    #expect(FileManager.default.fileExists(atPath: temp.url.path), "the folder is made at the start")
}

@MainActor @Test func a708_aFolderThatCannotBeMadeIsShown() throws {
    // A file where the folder should be: `prepare` throws, the model is not made,
    // and no record is read or written.
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let blocked = temp.url.appendingPathComponent("blocked")
    try Data().write(to: blocked)
    #expect(throws: (any Error).self) {
        _ = try PhoneRoot.model(for: .live, folder: PhoneFolder(url: blocked), life: FakeLife(), names: FakeName())
    }
    #expect(FileManager.default.fileExists(atPath: blocked.appendingPathComponent("hosts.json").path) == false)
}

@MainActor @Test func a708_theLineIsTheWordOfTheDot() throws {
    #expect(try x_values(x_host(chats: [x_chat("c", workspace: "ws")])).workspaces.first?.detail == "Idle")
    #expect(try x_values(x_host(chats: [])).workspaces.first?.detail == "Idle", "no chat: idle, as the Mac's dot")
    #expect(try x_values(x_host(chats: [x_chat("c", workspace: "ws", state: .running)])).workspaces.first?.detail == "Working")
    var unread = x_chat("c", workspace: "ws")
    unread.lastSeq = 3
    #expect(try x_values(x_host(chats: [unread])).workspaces.first?.detail == "Unread")
    let failed = ["c": PhoneChatFacts(seenSeq: 0, lastTurnFailed: true, approvalTool: "")]
    #expect(try x_values(x_host(chats: [x_chat("c", workspace: "ws")]), facts: failed).workspaces.first?.detail == "Error")
}

@MainActor @Test func a708_theToolComesFromTheChatThatWaitsNow() throws {
    var waiting = x_chat("b", workspace: "ws")
    waiting.pendingApprovals = 1
    let old = x_chat("a", workspace: "ws")
    let host = try x_host(chats: [old, waiting])
    // A stale tool of a chat that does not wait is never used.
    let stale = ["a": PhoneChatFacts(seenSeq: 0, lastTurnFailed: false, approvalTool: "Bash")]
    #expect(x_values(host, facts: stale).workspaces.first?.detail == "Needs you")
    let own = ["a": stale["a"] ?? PhoneChatFacts(seenSeq: 0, lastTurnFailed: false, approvalTool: ""),
               "b": PhoneChatFacts(seenSeq: 0, lastTurnFailed: false, approvalTool: "Write")]
    #expect(x_values(host, facts: own).workspaces.first?.detail == "Approve or deny: Write")
}

@MainActor @Test func a708_theListIsTheMacs() throws {
    // The Mac lists every state but archived and restoring.
    for (state, listed) in [(BNWorkspaceState.ready, true), (.creating, true), (.failed, true), (.archiving, true), (.moved, true),
                            (.archived, false), (.restoring, false)] {
        #expect(try x_values(x_host(chats: [], workspaceState: state)).workspaces.isEmpty == !listed, "\(state)")
    }
    let values = try x_values(x_host(chats: [x_chat("c", workspace: "ws")]))
    #expect(values.workspaces.map(\.group) == [.inProgress], "one list: the phone has no group of its own")
    #expect(values.recordIDs == ["r"])
    #expect(values.workspaces.first?.detail == "Idle")
}

@MainActor @Test func a708_theOrderIsDotThenNewest() throws {
    var snapshot = BNHostSnapshot()
    var project = BNProject()
    project.projectID = "p"
    snapshot.projects = [project]
    var chats: [BNChat] = []
    for (id, created, pending) in [("a", UInt64(1), UInt32(0)), ("b", 2, 0), ("c", 1, 1)] {
        var space = BNWorkspace()
        space.workspaceID = id
        space.projectID = "p"
        space.state = .ready
        space.createdMs = created
        snapshot.workspaces.append(space)
        var chat = x_chat("chat-\(id)", workspace: id)
        chat.pendingApprovals = pending
        chats.append(chat)
    }
    snapshot.chats = chats
    var reset = BNHostMessage()
    reset.resumeReset.handle = 1
    reset.resumeReset.host.snapshot = snapshot
    var host = try x_host(chats: [])
    var work = WorkState()
    _ = WorkStore.reduce(&work, reset)
    host.work = work
    #expect(x_values(host).workspaces.map(\.id) == ["c", "b", "a"], "needs you first, then the newest")
}

@MainActor @Test func a708_thePillLosesItsColorWhileItsHostShowsARow() throws {
    #expect(try x_values(x_host(chats: [])).hostMuted == false)
    #expect(try x_values(x_host(chats: [], row: .revoked)).hostMuted)
    #expect(try x_values(x_host(chats: [], row: .revoked)).host.color == PhoneTheme.Machine.home, "the machine keeps its color: no tag on the rows")
}

@MainActor @Test func a708_hostRowOfAHost() throws {
    #expect(try PhoneRoot.hostRow(of: x_host(chats: [])) == nil)
    #expect(try PhoneRoot.hostRow(of: x_host(chats: [], row: .unreachable)) == PairedHostRow(recordID: "r", name: "Home Mac", row: .unreachable))
    #expect(ChatValues.sample.hostRow == nil)
    #expect(TerminalValues.sample.hostRow == nil)
}

@MainActor @Test func a708_aGoneWorkspaceTakesTheAppBack() throws {
    let route = PhoneLiveRoute.chat(recordID: "r", workspaceID: "ws")
    let over = PhoneLiveRoute.terminal(recordID: "r", workspaceID: "ws")
    let here = try x_host(chats: [])
    #expect(PhoneRoot.pruned([route, over], hosts: [here]) == [route, over])
    #expect(PhoneRoot.pruned([route, over], hosts: []) == [], "the record is gone")
    #expect(PhoneRoot.pruned([PhoneLiveRoute.chat(recordID: "r", workspaceID: "other")], hosts: [here]) == [])
    #expect(PhoneRoot.pruned([route], hosts: [try x_host(chats: [], workspaceState: .archived)]) == [], "an archived workspace is gone from the list")
    let behind = try x_host(chats: [], catchingUp: true)
    var empty = behind
    empty.work = WorkState()
    #expect(PhoneRoot.pruned([route], hosts: [empty]) == [route], "a host that catches up has not said yet")
    empty.catchingUp = false
    #expect(PhoneRoot.pruned([route], hosts: [empty]) == [])
}

// MARK: Two records that hold the same workspace

/// Two hosts, each with the workspace `ws-1`, its chats `chat-1` and `chat-2`,
/// and one terminal; one record for each, in one model.
@MainActor
private func x_two() async throws -> (model: PhoneModel, hosts: [PhoneTestHost], records: [HostRecord], folder: PhoneTempFolder) {
    let folder = try PhoneTempFolder().make()
    let keys = MemoryDeviceKeys()
    var hosts: [PhoneTestHost] = []
    var records: [HostRecord] = []
    for (index, port) in [7433, 7434].enumerated() {
        let host = PhoneTestHost()
        var snapshot = phoneSnapshot()
        var second = snapshot.chats[0]
        second.chatID = "chat-2"
        snapshot.chats.append(second)
        var terminal = BNTerminalInfo()
        terminal.terminalID = "term-\(index + 1)"
        terminal.workspaceID = "ws-1"
        terminal.state = .running
        snapshot.terminals = [terminal]
        await host.set(snapshot: snapshot)
        await host.set(session: phoneSession(seq: 10), for: "chat-1")
        await host.set(session: phoneSession(chat: "chat-2", seq: 4), for: "chat-2")
        let url = try #require(URL(string: "ws://127.0.0.1:\(port)/v1/socket"))
        records.append(try await pairedRecord(id: "rec-\(index + 1)", name: "Mac \(index + 1)", url: url, host: host, keys: keys))
        hosts.append(host)
    }
    try folder.records.save(records)
    let (first, second) = (hosts[0], hosts[1])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { PhoneTestDialer(host: $0.port == 7434 ? second : first, url: $0) }, hasTailnet: { true },
        timing: phoneTestTiming, makeTerminalSurface: { PhoneRecordingSurface() })
    model.start()
    await phoneEventually("both ready") { model.hosts.count == 2 && model.hosts.allSatisfy { $0.state == .ready && !$0.catchingUp } }
    return (model, hosts, records, folder)
}

@MainActor @Test func a708_twoRecordsHoldingOneWorkspaceStayApart() async throws {
    let (model, hosts, _, folder) = try await x_two()
    defer { folder.remove() }
    let values = PhoneRoot.workspacesValues(hosts: model.hosts, facts: model.chatFacts, notificationsOff: false, now: Date())
    #expect(values.workspaces.map(\.id) == ["ws-1", "ws-1"])
    #expect(Set(values.recordIDs) == ["rec-1", "rec-2"], "each row knows its record")
    // The chat of the second record is watched on the second host only.
    PhoneRoot.chatScreenOpened(model: model, recordID: "rec-2", workspaceID: "ws-1")
    #expect(model.chatRecordID == "rec-2")
    await phoneEventually("subscribed on the second host") { await hosts[1].activeStreams().contains("session:chat-1") }
    #expect(await hosts[0].activeStreams().contains("session:chat-1") == false)
    #expect(PhoneRoot.chatValues(of: model, recordID: "rec-1", workspaceID: "ws-1") == nil, "the chat on screen is of the other record")
    #expect(PhoneRoot.chatValues(of: model, recordID: "rec-2", workspaceID: "ws-1") != nil)
    await model.stop()
}

@MainActor @Test func a708_everyCommandOfAChatReachesItsHostWithItsChatID() async throws {
    let (model, hosts, _, folder) = try await x_two()
    defer { folder.remove() }
    PhoneRoot.chatScreenOpened(model: model, recordID: "rec-2", workspaceID: "ws-1")
    await phoneEventually("current") { model.chat?.chatID == "chat-1" && !model.chatCatchingUp }
    let actions = PhoneRoot.chatActions(of: model, recordID: "rec-2", back: {}, openTerminal: {})
    try await actions.send("hello")
    actions.stop()
    actions.answer("chat-1", "req-1", .allowOnce, "c-1")
    actions.loadOlder()
    await phoneEventually("the four commands, on the second host, with the chat") {
        let commands = await hosts[1].commands
        let sent = commands.contains { if case .sendPrompt(let c) = $0 { c.chatID == "chat-1" } else { false } }
        let stopped = commands.contains { if case .interruptChat(let c) = $0 { c.chatID == "chat-1" } else { false } }
        let answered = commands.contains { if case .answerApproval(let c) = $0 { c.chatID == "chat-1" && c.requestID == "req-1" } else { false } }
        let older = commands.contains { if case .readEvents(let c) = $0 { c.chatID == "chat-1" } else { false } }
        return sent && stopped && answered && older
    }
    let other = await hosts[0].commands
    #expect(!other.contains { if case .sendPrompt = $0 { true } else { false } }, "nothing reached the first host")
    #expect(!other.contains { if case .interruptChat = $0 { true } else { false } })
    #expect(!other.contains { if case .answerApproval = $0 { true } else { false } })
    #expect(!other.contains { if case .readEvents = $0 { true } else { false } })
    // A tab goes to the record of the screen.
    actions.selectChat("chat-2")
    await phoneEventually("the other chat, on the second host") { await hosts[1].activeStreams().contains("session:chat-2") }
    #expect(model.chatRecordID == "rec-2")
    #expect(await hosts[0].activeStreams().contains("session:chat-2") == false)
    await model.stop()
}

@MainActor @Test func a708_theTerminalRecordIsNeverTheFirstOfSeveral() throws {
    let one = try x_host(chats: [])
    var two = one
    two.record.id = "r2"
    // Listed by one host: that host. Listed by none, with several hosts: nothing.
    var listing = two
    var terminal = BNTerminalInfo()
    terminal.terminalID = "t"
    terminal.workspaceID = "ws"
    var message = BNHostMessage()
    message.resumeReset.handle = 1
    var snapshot = BNHostSnapshot()
    snapshot.terminals = [terminal]
    message.resumeReset.host.snapshot = snapshot
    _ = HostStore.reduce(&listing.host, message)
    #expect(PhoneRoot.terminalRecord(of: "t", wanted: nil, hosts: [one, listing]) == "r2")
    #expect(PhoneRoot.terminalRecord(of: "new", wanted: nil, hosts: [one, listing]) == nil, "never the first of several")
    #expect(PhoneRoot.terminalRecord(of: "new", wanted: nil, hosts: [one]) == "r", "the only record there is")
    #expect(PhoneRoot.terminalRecord(of: "new", wanted: "r2", hosts: [one, listing]) == "r2", "the record of the screen")
    #expect(PhoneRoot.terminalRecord(of: "t", wanted: nil, hosts: []) == nil)
}

@MainActor @Test func a708_aTerminalTabThatItsHostDoesNotListYet() throws {
    let host = try x_host(chats: [])
    let tabs = PhoneRoot.terminalTabs(on: host, workspaceID: "ws", watched: "new")
    #expect(tabs.map(\.id) == ["new"])
    #expect(tabs.first?.selected == true)
    #expect(tabs.first?.machine.name == "Home Mac", "the machine of the record of the screen")
}

@MainActor @Test func a708_theChatStaysWhenTheTerminalCoversIt() async throws {
    let (model, hosts, _, folder) = try await x_two()
    defer { folder.remove() }
    PhoneRoot.chatScreenOpened(model: model, recordID: "rec-1", workspaceID: "ws-1")
    model.watchChat("chat-2", on: "rec-1")
    await phoneEventually("current") { model.chat?.chatID == "chat-2" && !model.chatCatchingUp }
    let subscribes = await hosts[0].subscribes.filter { $0 == "session:chat-2" }.count
    let cover = PhoneLiveRoute.terminal(recordID: "rec-1", workspaceID: "ws-1")
    let chat = PhoneLiveRoute.chat(recordID: "rec-1", workspaceID: "ws-1")
    PhoneRoot.pathChanged([chat, cover], model: model)
    #expect(model.chat?.chatID == "chat-2", "a terminal over the chat leaves it watched")
    // The terminal goes back: the screen of the chat opens again.
    PhoneRoot.pathChanged([chat], model: model)
    PhoneRoot.chatScreenOpened(model: model, recordID: "rec-1", workspaceID: "ws-1")
    #expect(model.chat?.chatID == "chat-2", "the chat that the owner chose, not the newest")
    #expect(model.chatCatchingUp == false, "no new catching up")
    #expect(await hosts[0].subscribes.filter { $0 == "session:chat-2" }.count == subscribes, "no new subscription")
    PhoneRoot.pathChanged([], model: model)
    #expect(model.chat == nil, "no chat in the path any more")
    await model.stop()
}

@MainActor @Test func a708_thePresenceFollowsTheChatWhileTheAppIsActive() async throws {
    let (model, hosts, _, folder) = try await x_two()
    defer { folder.remove() }
    PhoneRoot.presenceFollows(model: model, phase: .active, chatID: "chat-2")
    await phoneEventually("the presence names the chat") { await hosts[0].presences.last?.chatID == "chat-2" }
    let count = await hosts[0].presences.count
    PhoneRoot.presenceFollows(model: model, phase: .background, chatID: "chat-1")
    PhoneRoot.presenceFollows(model: model, phase: .inactive, chatID: "chat-1")
    try await Task.sleep(for: .milliseconds(50))
    #expect(await hosts[0].presences.count == count, "nothing is sent while the app is not active")
    await model.stop()
}

@MainActor @Test func a708_theScenePhasesReachTheLifeOfTheApp() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let host = PhoneTestHost()
    await host.set(snapshot: phoneSnapshot())
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    let life = SystemPhoneLife()
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: life, names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { PhoneTestDialer(host: host, url: $0) }, hasTailnet: { true }, timing: phoneTestTiming)
    let running = Task { await AppLife(model: model).run() }
    PhoneRoot.scenePhaseChanged(.inactive, life: life)
    PhoneRoot.scenePhaseChanged(.active, life: life)
    await phoneEventually("active starts the model") { model.hosts.first?.state == .ready }
    await model.stop()
    running.cancel()
}

@MainActor @Test func a708_aRequestThatWaitsIsPairingFromTheFirstFrame() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    _ = try PairingSession.makeRequest(
        code: "K7QDM2XR9FTP", phoneName: "Marc's iPhone", shownName: "home-mac", host: "127.0.0.1", port: 7433, pairAgainRecordID: nil,
        keys: keys, file: folder.pairing, now: Date())
    let host = PhoneTestHost()
    let model = phoneModel(folder, host: host, keys: keys)
    let flow = PairingFlow(phoneName: "Marc's iPhone", actions: A709Calls().actions)
    PhoneRoot.began(model: model, flow: flow)
    #expect(model.pairingRequest != nil)
    let state = PhoneRoot.pairingState(of: model)
    #expect(state != nil, "the request counts before its first state")
    #expect(PhoneRoot.screen(hosts: model.hosts, pairingState: state, flowOpen: flow.isOpen) == .pairing)
    #expect(flow.isOpen, "the flow follows at once")
    if case .session = flow.stage {} else { Issue.record("the flow shows the request, not the first screen: \(flow.stage)") }
    #expect(flow.progress?.name == "home-mac")
    await model.stop()
}
