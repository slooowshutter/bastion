import Foundation
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

// Card A1602 (CONTRACTS-16.md 2.4 rule 3): a Mac whose engine is too old for
// this phone (row 24, `updateHost`) says "Needs an update" in the machines
// sheet, with the line "Update Bastion on <machine> from your Mac." and its
// "Try again"; a phone too old for its Mac (row 5) and every other row stay
// as card A3101 made them.

private let a1602Shots = URL(fileURLWithPath: "/tmp/a1602-shots")

private func a1602_host(id: String, state: ConnectionState, row: HostRow? = nil) throws -> PhoneHost {
    let url = try #require(URL(string: "ws://100.64.0.1:7433/v1/socket"))
    let record = HostRecord(id: id, name: "Mac \(id)", shortName: id, colorHex: "#4ade80", endpoint: .webSocket(url: url), deviceID: "d")
    return PhoneHost(record: record, state: state, row: row, host: HostState(), work: WorkState(), catchingUp: false)
}

@MainActor @Test func a1602_aMacTooOldForThisPhoneNeedsAnUpdateFromTheMac() throws {
    let hosts = [
        try a1602_host(id: "old", state: .rejected(.updateRequired), row: .updateHost),
        try a1602_host(id: "phone", state: .rejected(.updateRequired), row: .updateThisApp),
        try a1602_host(id: "away", state: .connecting, row: .unreachable),
    ]
    let machines = PhoneRoot.workspacesValues(hosts: hosts, facts: [:], notificationsOff: false, now: Date()).machines
    #expect(machines.map(\.link) == [.problem(.updateHost), .problem(.updateThisApp), .problem(.unreachable)])

    // The Mac too old: its state and the line of what to do, from the Mac.
    let old = machines[0]
    #expect(old.needsUpdate && old.isDown)
    #expect(old.stateWord == "Needs an update")
    #expect(old.updateLine == "Update Bastion on Mac old from your Mac.")
    #expect(old.workLine == nil, "no count for a Mac that is not connected")
    #expect(old.stateColor == PhoneTheme.Color.del, "not connected, in the color of a Mac that is not")
    #expect(old.spoken == "Mac old, Needs an update, 100.64.0.1, Update Bastion on Mac old from your Mac.")
    #expect(HostPill.spoken([old]) == "Host Mac old, needs an update")

    // This phone too old, and a Mac that does not answer: as before, with their row of 5.3.
    #expect(machines[1...].allSatisfy { !$0.needsUpdate && $0.updateLine == nil && $0.stateWord == "Not connected" })
    #expect(machines[1].spoken == "Mac phone, Not connected, 100.64.0.1")
}

@MainActor @Test func a1602_theLineFollowsTheNameOfTheMac() {
    var row = PhoneMachineRow(recordID: "w", machine: .work, address: "work-mac", link: .problem(.updateHost))
    #expect(row.updateLine == "Update Bastion on Work Mac from your Mac.")
    row.link = .connected
    #expect(row.updateLine == nil && row.stateWord == "Connected")
    row.link = .connecting
    #expect(row.updateLine == nil && !row.needsUpdate)
}

#if os(macOS)
/// The sheet over the workspaces, as `PhoneShots` draws `machines.png`: Home Mac connected, Work Mac too old. Kept
/// in /tmp/a1602-shots.
@MainActor @Test func a1602_aPictureOfTheSheet() throws {
    let machines = [
        PhoneMachineRow(recordID: "home", machine: .home, address: "home-mac", link: .connected, workspaces: 6, working: 2, needsYou: 1),
        PhoneMachineRow(recordID: "work", machine: .work, address: "work-mac", link: .problem(.updateHost)),
    ]
    let png = try PhoneSnapshot.png(
        drawing: PhoneSheetPicture {
            WorkspacesScreen(machines: machines).phoneTabBar(.workspaces)
        } sheet: {
            MachinesSheet(machines: machines)
        })
    #expect(!png.isEmpty)
    try FileManager.default.createDirectory(at: a1602Shots, withIntermediateDirectories: true)
    try png.write(to: a1602Shots.appendingPathComponent("a1602-phone-machines.png"))
    // At the largest text size the app follows, the line wraps and "Try again" stays whole.
    let large = try PhoneSnapshot.png(
        drawing: PhoneSheetPicture {
            WorkspacesScreen(machines: machines).phoneTabBar(.workspaces)
        } sheet: {
            MachinesSheet(machines: machines)
        }, dynamicTypeSize: PhoneTheme.largestTextSize)
    try large.write(to: a1602Shots.appendingPathComponent("a1602-phone-machines-large.png"))
}
#endif
