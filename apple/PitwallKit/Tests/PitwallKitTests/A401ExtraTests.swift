import Foundation
import Testing

@testable import PitwallKit

// Extra tests of card A401. They cover what A401ToolsTests.swift leaves open:
// the order of the three lists (CONTRACTS-4.md section 2: servers by `name`,
// devices by `name` with no case), and an upsert of a server that replaces the
// old one when its `state` changes.

private func a401extraServer(_ id: String, _ name: String, state: PWMcpServerState = .ready) -> PWMcpServer {
    var server = PWMcpServer()
    server.serverID = id
    server.name = name
    server.transport = .http
    server.url = "https://\(name).example.com/mcp"
    server.state = state
    return server
}

private func a401extraSubagent(_ id: String, organization: String, family: String, name: String) -> PWSubAgent {
    var subagent = PWSubAgent()
    subagent.subagentID = id
    subagent.organizationID = organization
    subagent.family = family
    subagent.name = name
    return subagent
}

private func a401extraDevice(_ id: String, _ name: String) -> PWDeviceTool {
    var device = PWDeviceTool()
    device.deviceID = id
    device.name = name
    return device
}

private func a401extraEvent(_ body: PWHostEvent.OneOf_Event) -> PWHostEvent {
    var event = PWHostEvent()
    event.event = body
    return event
}

@MainActor @Test func a401_theListsAreSorted() {
    let store = ToolsStore()
    var snapshot = PWHostSnapshot()
    snapshot.mcpServers = [a401extraServer("s3", "zulu"), a401extraServer("s1", "alpha"), a401extraServer("s2", "mike")]
    snapshot.subagents = [
        a401extraSubagent("a2", organization: "o1", family: "opencode", name: "docs"),
        a401extraSubagent("a1", organization: "o1", family: "claude", name: "quick"),
        a401extraSubagent("a3", organization: "o2", family: "claude", name: "alpha"),
    ]
    snapshot.devices = [a401extraDevice("d3", "zulu"), a401extraDevice("d1", "Alpha"), a401extraDevice("d2", "beta")]
    store.apply(snapshot: snapshot)

    #expect(store.servers.map(\.name) == ["alpha", "mike", "zulu"])
    #expect(store.subagents.map(\.subagentID) == ["a1", "a2", "a3"])
    // No case: "Alpha" comes before "beta" and "zulu".
    #expect(store.devices.map(\.name) == ["Alpha", "beta", "zulu"])
}

@MainActor @Test func a401_anEventKeepsTheOrder() {
    let store = ToolsStore()
    var snapshot = PWHostSnapshot()
    snapshot.mcpServers = [a401extraServer("s1", "files")]
    snapshot.devices = [a401extraDevice("d1", "Studio")]
    store.apply(snapshot: snapshot)

    _ = store.apply(event: a401extraEvent(.mcpServerUpserted(a401extraServer("s2", "archive"))))
    #expect(store.servers.map(\.name) == ["archive", "files"])
    _ = store.apply(event: a401extraEvent(.deviceUpserted(a401extraDevice("d2", "air"))))
    // No case: "air" comes before "Studio".
    #expect(store.devices.map(\.name) == ["air", "Studio"])
}

@MainActor @Test func a401_anUpsertReplacesTheServer() {
    let store = ToolsStore()
    var snapshot = PWHostSnapshot()
    snapshot.mcpServers = [a401extraServer("s1", "files", state: .ready)]
    store.apply(snapshot: snapshot)

    _ = store.apply(event: a401extraEvent(.mcpServerUpserted(a401extraServer("s1", "files", state: .failed))))
    #expect(store.servers.count == 1)
    #expect(store.servers.first?.serverID == "s1")
    #expect(store.servers.first?.state == .failed)
}
