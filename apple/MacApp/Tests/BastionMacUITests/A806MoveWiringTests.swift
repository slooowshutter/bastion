import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Acceptance tests of card A806: the hosts of the app for a move, and the
// lookup of a host by its `Welcome.host_id` (CONTRACTS-8.md section 9,
// 3.4). Each test first calls a function of A806, so before the card it
// stops at `notBuilt("A806")`.

private func a806Record(_ id: String, name: String, hostID: String?, local: Bool = false) throws -> HostRecord {
    let url = try #require(URL(string: "ws://100.64.0.7:7433/v1/socket"))
    let endpoint: HostRecord.Endpoint = local ? .local(socketPath: "/tmp/pw-a806/state/bastion.sock") : .webSocket(url: url)
    var record = HostRecord(id: id, name: name, shortName: name, colorHex: "#34d399", endpoint: endpoint, deviceID: "device-\(id)")
    record.firstHostID = hostID
    return record
}

private func a806Hosts(localMove: Bool = true, boxConnected: Bool = true) throws -> MoveHosts {
    MoveHosts(entries: [
        MoveHosts.Entry(record: try a806Record("rec-local", name: "This Mac", hostID: "host-local", local: true), connected: true, features: localMove ? ["terminals", "move"] : ["terminals"]),
        MoveHosts.Entry(record: try a806Record("rec-box", name: "build-box", hostID: "host-box"), connected: boxConnected, features: ["terminals", "move"]),
        MoveHosts.Entry(record: try a806Record("rec-new", name: "new-box", hostID: nil), connected: false, features: []),
    ])
}

private func a806Workspace(cameFrom: String) -> BNWorkspace {
    var workspace = BNWorkspace()
    workspace.workspaceID = "11111111-2222-4333-8444-555555555555"
    workspace.state = .ready
    workspace.cameFromHostID = cameFrom
    return workspace
}

@Test func a806_lookupByHostID() throws {
    let hosts = try a806Hosts()
    #expect(hosts.record(forHostID: "host-box")?.id == "rec-box")
    #expect(hosts.record(forHostID: "host-local")?.id == "rec-local")
    #expect(hosts.record(forHostID: "host-unknown") == nil)
    #expect(hosts.record(forHostID: "") == nil, "a record with no first welcome is never found by an empty ID")
    let menu = hosts.menuHosts
    #expect(menu.map(\.recordID) == ["rec-local", "rec-box", "rec-new"])
    #expect(menu[0] == MoveMenuHost(recordID: "rec-local", hostID: "host-local", name: "This Mac", isLocal: true, connected: true, hasMove: true))
    #expect(menu[1].hasMove && !menu[1].isLocal && menu[1].connected)
    #expect(menu[2].hostID.isEmpty && !menu[2].hasMove && !menu[2].connected)
}

@Test func a806_takeOfflineTargetsLocal() throws {
    let hosts = try a806Hosts()
    #expect(hosts.takeOfflineTarget(from: "rec-box")?.id == "rec-local")
    #expect(hosts.takeOfflineTarget(from: "rec-local") == nil, "a workspace of the Local engine is offline already")
    #expect(try a806Hosts(localMove: false).takeOfflineTarget(from: "rec-box") == nil, "a Local engine with no move")
}

@Test func a806_sendBackTargetsCameFrom() throws {
    let hosts = try a806Hosts()
    #expect(hosts.sendBackTarget(of: a806Workspace(cameFrom: "host-box"), from: "rec-local")?.id == "rec-box")
    #expect(hosts.sendBackTarget(of: a806Workspace(cameFrom: ""), from: "rec-local") == nil, "it never moved")
    #expect(hosts.sendBackTarget(of: a806Workspace(cameFrom: "host-unknown"), from: "rec-local") == nil)
    #expect(hosts.sendBackTarget(of: a806Workspace(cameFrom: "host-box"), from: "rec-box") == nil, "it is there already")
    #expect(try a806Hosts(boxConnected: false).sendBackTarget(of: a806Workspace(cameFrom: "host-box"), from: "rec-local") == nil, "not connected")
}
