import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Card A3101 (docs/TODO.md 3.1): the menu of the Machine item of the status
// bar says what the iPhone's Machines sheet says, and a machine that is not
// connected connects again on a click.

private func a3101_machines() -> [AppStatusState.Machine] {
    [
        AppStatusState.Machine(id: "local", name: "This Mac", isLocal: true, state: .ready, workspaces: 1),
        AppStatusState.Machine(id: "charlot", name: "charlot", state: .ready, address: "charlot", workspaces: 6, working: 2, needsYou: 1),
        AppStatusState.Machine(id: "work", name: "Work Mac", state: .offline("timed out")),
        AppStatusState.Machine(id: "air", name: "Air", state: .connecting),
    ]
}

@MainActor @Test func a3101_theMachinesMenuSaysWhatRunsAndConnectsAgain() throws {
    var state = AppStatusState()
    state.machines = a3101_machines()
    state.hostID = "charlot"
    var dialed: [String] = []
    var actions = AppStatusActions.none
    actions.connectAgain = { dialed.append($0) }
    let menu = try #require(AppStatusWords.host(state, actions)?.menu)
    #expect(menu.title == "Machines")
    #expect(
        menu.rows.map(\.detail) == [
            "Running here, on this Mac\n1 workspace",
            "Connected · charlot\n6 workspaces · 2 working · 1 needs you",
            "Not connected: timed out\nClick to connect again",
            "Connecting…",
        ])
    #expect(menu.rows.map { $0.run == nil } == [true, true, false, true], "only the machine that is down acts")
    menu.rows[2].run?()
    #expect(dialed == ["work"])

    // With no way to connect again, the row only tells.
    let quiet = try #require(AppStatusWords.host(state, .none)?.menu)
    #expect(quiet.rows[2].detail == "Not connected: timed out" && quiet.rows[2].run == nil)
}

@MainActor @Test func a3101_eachWorkspaceCountsOnce() throws {
    var work = WorkState()
    for (id, state) in [("ws-1", PWWorkspaceState.ready), ("ws-2", .ready), ("ws-3", .archived)] {
        var space = PWWorkspace()
        space.workspaceID = id
        space.state = state
        work.workspaces.append(space)
    }
    let chip = HostChip(id: "charlot", name: "charlot", shortName: "charlot", colorHex: "#4ade80")
    let dots = [
        ChatDotInfo(id: "c1", workspaceID: "ws-1", workspaceName: "", chatTitle: "", dot: .working),
        ChatDotInfo(id: "c2", workspaceID: "ws-1", workspaceName: "", chatTitle: "", dot: .working),
        ChatDotInfo(id: "c3", workspaceID: "ws-2", workspaceName: "", chatTitle: "", dot: .needsYou),
        ChatDotInfo(id: "c4", workspaceID: "elsewhere", workspaceName: "", chatTitle: "", dot: .working),
    ]
    var machines = [
        AppStatusState.Machine(id: "charlot", name: "charlot"), AppStatusState.Machine(id: "local", name: "This Mac", isLocal: true),
    ]
    let url = try #require(URL(string: "ws://charlot:7433/v1/socket"))
    AppStatusReader.addWork(
        to: &machines, hosts: [WorkHost(chip: chip, work: work)], dots: dots,
        address: { $0 == "charlot" ? .webSocket(url: url) : .local(socketPath: "/tmp/s") })
    #expect(machines[0].address == "charlot")
    #expect(machines[0].workspaces == 2, "an archived workspace is not listed")
    #expect(machines[0].working == 1 && machines[0].needsYou == 1, "a workspace counts once, a chat elsewhere not at all")
    #expect(machines[1].address == "" && machines[1].workspaces == 0)
}
