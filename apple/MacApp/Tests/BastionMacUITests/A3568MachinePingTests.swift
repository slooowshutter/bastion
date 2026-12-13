import Testing
@testable import BastionMacUI

@MainActor @Test func a3568_remoteLatencyFollowsTheMachineAndPreservesTheOfflineAction() throws {
    var state = AppStatusState()
    state.machines = [
        .init(id: "l", name: "Here", isLocal: true, pingMs: 1),
        .init(id: "a", name: "Home", address: "home", workspaces: 1, pingMs: 18),
        .init(id: "b", name: "Nearby", pingMs: 0),
        .init(id: "c", name: "Away", state: .offline("Closed"), pingMs: 55),
    ]
    state.hostID = "a"
    var actions = AppStatusActions.none
    var dialed: String?
    actions.connectAgain = { dialed = $0 }
    let item = try #require(AppStatusWords.host(state, actions))
    #expect(item.text == "Home")
    #expect(item.detail == "18 ms")
    #expect(item.tooltip == "Runs on Home, 18 ms round trip")
    let menu = try #require(item.menu)
    #expect(menu.rows.map(\.detail) == [
        "Running here, on this Mac",
        "Connected · home · 18 ms\n1 workspace",
        "Connected · <1 ms",
        "Not connected: Closed\nClick to connect again",
    ])
    menu.rows.last?.run?()
    #expect(dialed == "c")
    state.hostID = "b"
    #expect(AppStatusWords.host(state, .none)?.detail == "<1 ms")
    state.machines[2].pingMs = nil
    #expect(AppStatusWords.host(state, .none)?.detail == nil)
    #expect(AppStatusWords.host(state, .none)?.tooltip == "Runs on Nearby")
    state.hostID = "l"
    #expect(AppStatusWords.host(state, .none)?.detail == "this computer")
}
