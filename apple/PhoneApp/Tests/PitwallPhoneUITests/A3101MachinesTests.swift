import Foundation
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

// Card A3101 (docs/TODO.md 3.1, "Where the list opens"): the host pill opens
// the machines sheet, one row for each paired host with its state now.

private func a3101_host(id: String, state: ConnectionState, row: HostRow? = nil, chats: [PWSessionState] = []) throws -> PhoneHost {
    var snapshot = PWHostSnapshot()
    for (index, chatState) in chats.enumerated() {
        var space = PWWorkspace()
        space.workspaceID = "ws-\(index)"
        space.name = "Space \(index)"
        space.state = .ready
        snapshot.workspaces.append(space)
        var chat = PWChat()
        chat.chatID = "chat-\(index)"
        chat.workspaceID = space.workspaceID
        chat.state = chatState
        snapshot.chats.append(chat)
    }
    var reset = PWHostMessage()
    reset.resumeReset.handle = 1
    reset.resumeReset.host.snapshot = snapshot
    var host = HostState()
    _ = HostStore.reduce(&host, reset)
    var work = WorkState()
    _ = WorkStore.reduce(&work, reset)
    let url = try #require(URL(string: "ws://100.64.0.1:7433/v1/socket"))
    let record = HostRecord(id: id, name: "Mac \(id)", shortName: id, colorHex: "#4ade80", endpoint: .webSocket(url: url), deviceID: "d")
    return PhoneHost(record: record, state: state, row: row, host: host, work: work, catchingUp: false)
}

@MainActor @Test func a3101_eachHostIsAMachineWithItsState() throws {
    let hosts = [
        try a3101_host(id: "a", state: .ready, chats: [.running, .requiresAction, .idle]),
        try a3101_host(id: "b", state: .connecting, row: .unreachable),
        try a3101_host(id: "c", state: .handshaking),
    ]
    let machines = PhoneRoot.workspacesValues(hosts: hosts, facts: [:], notificationsOff: false, now: Date()).machines
    #expect(machines.map(\.recordID) == ["a", "b", "c"], "in the order of the records")
    #expect(machines.map(\.link) == [.connected, .problem(.unreachable), .connecting])
    #expect(machines[0].address == "100.64.0.1", "the usual port is left out")
    #expect(machines[0].workspaces == 3 && machines[0].working == 1 && machines[0].needsYou == 1)
    #expect(machines[0].workLine == "3 workspaces · 1 working · 1 needs you")
    #expect(machines[1].workLine == nil && machines[2].workLine == nil, "no count for a Mac that is not connected")
    #expect(machines.map(\.stateWord) == ["Connected", "Not connected", "Connecting…"])
}

@MainActor @Test func a3101_theWordsOfARow() {
    var row = PhoneMachineRow(recordID: "r", machine: .home, address: "home-mac", link: .connected)
    #expect(row.workLine == "No workspace yet")
    row.workspaces = 1
    #expect(row.workLine == "1 workspace")
    row.workspaces = 4
    row.needsYou = 2
    #expect(row.workLine == "4 workspaces · 2 need you")
    #expect(row.spoken == "Home Mac, Connected, home-mac, 4 workspaces · 2 need you")
    #expect(HostPill.spoken([row]) == "Host Home Mac, connected")
    #expect(HostPill.spoken(PhoneSample.machines) == "Host Home Mac, connected, and 1 more machine")
    #expect(HostPill.spoken([]) == "")
}

@MainActor @Test func a3101_theSheetOpensByNameAndDraws() {
    #expect(PhoneRoot.ideasScreen(for: ["--screen", "machines"]) == .machines)
    #expect(PhoneRoot.path(for: ["--screen", "machines"]) == [])
}

/// `--away-mac`: a second record that never answers shows "Can't reach" on
/// the real path of the model, and the fixture host beside it connects.
@MainActor @Test func a3101_theAwayMacOfTheFixtureCannotBeReached() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    #expect(try FixtureHost.folder(in: temp.url).records.load().count == 1, "one record without the flag")
    let folder = try FixtureHost.folder(in: temp.url, away: true)
    #expect(try folder.records.load().map(\.id) == [FixtureHost.recordID, FixtureHost.awayRecord.id])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { FixtureHost.dialer($0) }, hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    await phoneEventually("home ready, work unreachable") {
        model.hosts.first?.state == .ready && model.hosts.last?.row == .unreachable
    }
    let machines = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    #expect(machines.map(\.link) == [.connected, .problem(.unreachable)])
    #expect(machines[1].address == "100.101.102.103")
    await model.stop()
}
