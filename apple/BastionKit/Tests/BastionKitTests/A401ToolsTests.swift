import Foundation
import Testing

@testable import BastionKit

// Acceptance tests of card A401: the part 4 state of a host (`ToolsStore`)
// and the commands of part 4 (`ToolCommands.swift`), against a scripted
// host. The rules are in the doc comments of `Tools/ToolsStore.swift` and
// `Connection/ToolCommands.swift`.

private let fast = ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0])

/// A host in memory: the handshake, the pings, and what the test set as the
/// answer of each command. It keeps every command that it got.
private actor ToolsHost {
    private var queue: [Data?] = []
    private var waiter: CheckedContinuation<Data?, Never>?
    private var open = true
    private(set) var commands: [BNCommand] = []
    private var answer: @Sendable (BNCommand) -> BNCommandResult.OneOf_Result? = { _ in nil }

    func set(answer: @escaping @Sendable (BNCommand) -> BNCommandResult.OneOf_Result?) { self.answer = answer }

    func next() async -> Data? {
        if !queue.isEmpty { return queue.removeFirst() }
        guard open else { return nil }
        return await withCheckedContinuation { waiter = $0 }
    }

    private func push(_ frame: Data?) {
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: frame)
        } else {
            queue.append(frame)
        }
    }

    func close() {
        guard open else { return }
        open = false
        push(nil)
    }

    func received(_ frame: Data) throws {
        guard open else { throw TransportError.notConnected("closed") }
        guard case .message(let message)? = try? FrameCodec.decodeFromClient(frame) else { return }
        var reply = BNHostMessage()
        switch message.body {
        case .hello:
            reply.welcome.protocol = 1
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .command(let command):
            commands.append(command)
            reply.commandResult.commandID = command.commandID
            reply.commandResult.result = answer(command) ?? .done(BNDone())
        default:
            return
        }
        if let frame = try? FrameCodec.encode(reply) { push(frame) }
    }
}

private struct ToolsDialer: TransportDialer {
    let host: ToolsHost
    func dial() async throws -> any Transport { ToolsTransport(host: host) }
}

private struct ToolsTransport: Transport {
    let host: ToolsHost
    func send(_ frame: Data) async throws { try await host.received(frame) }
    func receive() async throws -> Data? { await host.next() }
    func close() async { await host.close() }
}

private func connected(_ host: ToolsHost) async -> Connection {
    let connection = Connection(dialer: ToolsDialer(host: host), credentials: Credentials(deviceID: "d", token: "t", build: "b"), timing: fast)
    await connection.start()
    return connection
}

private func server(_ id: String, _ name: String, state: BNMcpServerState = .ready) -> BNMcpServer {
    var server = BNMcpServer()
    server.serverID = id
    server.name = name
    server.transport = .http
    server.url = "https://\(name).example.com/mcp"
    server.auth = .oauth
    server.enabled = true
    server.state = state
    return server
}

private func subagent(_ id: String, organization: String, family: String, name: String, prompt: String = "") -> BNSubAgent {
    var subagent = BNSubAgent()
    subagent.subagentID = id
    subagent.organizationID = organization
    subagent.family = family
    subagent.name = name
    subagent.description_p = "Does \(name) things."
    subagent.prompt = prompt
    return subagent
}

private func device(_ id: String, _ name: String) -> BNDeviceTool {
    var device = BNDeviceTool()
    device.deviceID = id
    device.name = name
    return device
}

private func event(_ body: BNHostEvent.OneOf_Event) -> BNHostEvent {
    var event = BNHostEvent()
    event.event = body
    return event
}

private func removed(_ id: String) -> BNRemoved {
    var removed = BNRemoved()
    removed.id = id
    return removed
}

@Test func a401_deviceStreamName() {
    #expect(StreamName("device") == .device)
    #expect(StreamName.device.name == "device")
    for bad in ["Device", "device ", "device:", "device:3f8a2b1c-4d5e-4f60-8a7b-9c0d1e2f3a4b", "devices"] {
        #expect(StreamName(bad) == nil, "\(bad) must not parse")
    }
}

@MainActor @Test func a401_snapshotReplacesLists() {
    let store = ToolsStore()
    var snapshot = BNHostSnapshot()
    snapshot.mcpServers = [server("s2", "notion"), server("s1", "files")]
    snapshot.subagents = [
        subagent("a3", organization: "o2", family: "claude", name: "alpha"),
        subagent("a2", organization: "o1", family: "opencode", name: "docs"),
        subagent("a1", organization: "o1", family: "claude", name: "quick"),
    ]
    snapshot.devices = [device("d2", "studio"), device("d1", "Air")]
    store.apply(snapshot: snapshot)
    #expect(store.servers.map(\.name) == ["files", "notion"])
    #expect(store.subagents.map(\.subagentID) == ["a1", "a2", "a3"])
    #expect(store.devices.map(\.name) == ["Air", "studio"])

    // A second snapshot replaces every list, also with empty ones.
    var second = BNHostSnapshot()
    second.mcpServers = [server("s3", "linear")]
    store.apply(snapshot: second)
    #expect(store.servers.map(\.serverID) == ["s3"])
    #expect(store.subagents.isEmpty && store.devices.isEmpty)
}

@MainActor @Test func a401_eventsUpsertAndRemove() {
    let store = ToolsStore()
    var snapshot = BNHostSnapshot()
    snapshot.mcpServers = [server("s1", "files")]
    store.apply(snapshot: snapshot)

    #expect(store.apply(event: event(.mcpServerUpserted(server("s2", "archive")))) == .servers)
    #expect(store.servers.map(\.name) == ["archive", "files"])
    #expect(store.apply(event: event(.mcpServerUpserted(server("s1", "files", state: .failed)))) == .servers)
    #expect(store.servers.count == 2 && store.servers.first { $0.serverID == "s1" }?.state == .failed)
    #expect(store.apply(event: event(.mcpServerRemoved(removed("s2")))) == .servers)
    #expect(store.servers.map(\.serverID) == ["s1"])
    // A removal of a server that is not there is no error.
    #expect(store.apply(event: event(.mcpServerRemoved(removed("nope")))) == .servers)
    #expect(store.servers.map(\.serverID) == ["s1"])

    #expect(store.apply(event: event(.subagentUpserted(subagent("a1", organization: "o1", family: "claude", name: "quick")))) == .subagents)
    #expect(store.subagents.map(\.name) == ["quick"])
    #expect(store.apply(event: event(.subagentRemoved(removed("a1")))) == .subagents)
    #expect(store.subagents.isEmpty)

    #expect(store.apply(event: event(.deviceUpserted(device("d1", "studio")))) == .devices)
    var connected = device("d1", "studio")
    connected.connected = true
    #expect(store.apply(event: event(.deviceUpserted(connected))) == .devices)
    #expect(store.devices.count == 1 && store.devices[0].connected)
    #expect(store.apply(event: event(.deviceRemoved(removed("d1")))) == .devices)
    #expect(store.devices.isEmpty)

    // An event of another part changes nothing here.
    var organization = BNOrganization()
    organization.organizationID = "o1"
    #expect(store.apply(event: event(.organizationUpserted(organization))) == nil)
    #expect(store.servers.map(\.serverID) == ["s1"])
}

@MainActor @Test func a401_subagentPromptIsNeverKeptFromStream() {
    let store = ToolsStore()
    var snapshot = BNHostSnapshot()
    snapshot.subagents = [subagent("a1", organization: "o1", family: "claude", name: "quick", prompt: "You list files.")]
    store.apply(snapshot: snapshot)
    #expect(store.subagents.count == 1 && store.subagents[0].prompt.isEmpty)
    _ = store.apply(event: event(.subagentUpserted(subagent("a2", organization: "o1", family: "claude", name: "slow", prompt: "You think."))))
    #expect(store.subagents.count == 2 && store.subagents.allSatisfy { $0.prompt.isEmpty })
}

@MainActor @Test func a401_toolsChangedAsksForTheChatsShown() {
    let store = ToolsStore()
    var changed = BNToolsChanged()
    changed.organizationID = "o1"
    let organizationWide = store.apply(event: event(.toolsChanged(changed)))
    #expect(organizationWide == .tools(organizationID: "o1", workspaceID: ""))
    #expect(organizationWide?.asksForChat(organizationID: "o1", workspaceID: "w1") == true)
    #expect(organizationWide?.asksForChat(organizationID: "o1", workspaceID: "w2") == true)
    #expect(organizationWide?.asksForChat(organizationID: "o2", workspaceID: "w3") == false)

    changed.workspaceID = "w1"
    let oneWorkspace = store.apply(event: event(.toolsChanged(changed)))
    #expect(oneWorkspace == .tools(organizationID: "o1", workspaceID: "w1"))
    #expect(oneWorkspace?.asksForChat(organizationID: "o1", workspaceID: "w1") == true)
    #expect(oneWorkspace?.asksForChat(organizationID: "o1", workspaceID: "w2") == false)
    #expect(oneWorkspace?.asksForChat(organizationID: "o2", workspaceID: "w1") == false)

    #expect(ToolsChange.servers.asksForChat(organizationID: "o2", workspaceID: "w3"))
    #expect(!ToolsChange.subagents.asksForChat(organizationID: "o1", workspaceID: "w1"))
    #expect(!ToolsChange.devices.asksForChat(organizationID: "o1", workspaceID: "w1"))
}

@Test func a401_setSecretSendsValueOnce() async throws {
    let host = ToolsHost()
    let connection = await connected(host)
    try await connection.setMcpSecret(serverID: "s1", slot: "env:FILES_TOKEN", value: "tok-123456")
    let secrets = await host.commands.compactMap { command -> BNSetMcpSecret? in
        if case .setMcpSecret(let set)? = command.body { set } else { nil }
    }
    #expect(secrets.count == 1)
    #expect(secrets.first?.serverID == "s1" && secrets.first?.slot == "env:FILES_TOKEN" && secrets.first?.value == "tok-123456")
    await connection.stop()
}

@Test func a401_setSecretNeverInDescription() async throws {
    var set = BNSetMcpSecret()
    set.serverID = "s1"
    set.slot = "header"
    set.value = "tok-ünï"
    for text in [set.debugDescription, String(reflecting: set)] {
        #expect(!text.contains("tok-"), "\(text)")
        #expect(text == "SetMcpSecret(serverID: s1, slot: header, value: 9 bytes)")
    }

    // An error of the host for this command does not carry the value either.
    let host = ToolsHost()
    await host.set { _ in
        var error = BNError()
        error.code = .invalidArgument
        error.message = "a slot that this server does not allow"
        return .error(error)
    }
    let connection = await connected(host)
    do {
        try await connection.setMcpSecret(serverID: "s1", slot: "nope", value: "tok-secret-value")
        Issue.record("the error of the host was not thrown")
    } catch let error as CommandError {
        #expect(error.code == .invalidArgument)
        #expect(!"\(error)".contains("tok-secret-value") && !String(reflecting: error).contains("tok-secret-value"))
    }
    await connection.stop()
}

@Test func a401_commandsBuildTheRightBody() async throws {
    let host = ToolsHost()
    await host.set { command in
        switch command.body {
        case .upsertMcpServer(let upsert)?:
            var server = upsert.server
            server.state = .connecting
            return .mcpServer(server)
        case .finishMcpLogin, .reconnectMcpServer:
            return .mcpServer(server("s1", "notion", state: .connecting))
        case .beginMcpLogin:
            var login = BNMcpLogin()
            login.flowID = "f1"
            login.authorizeURL = "https://mcp.notion.com/authorize?state=abc"
            return .mcpLogin(login)
        case .listChatTools(let list)?:
            var tools = BNChatTools()
            tools.chatID = list.chatID
            return .chatTools(tools)
        case .upsertSubagent(let upsert)?:
            return .subagent(upsert.subagent)
        case .readSubagent:
            return .subagent(subagent("a1", organization: "o1", family: "claude", name: "quick", prompt: "You list files."))
        case .registerDevice(let register)?:
            return .device(device("d", register.name))
        case .runDeviceCommand:
            var result = BNDeviceRunResult()
            result.exitCode = 0
            result.output = "studio\n"
            return .deviceRunResult(result)
        default:
            return nil
        }
    }
    let connection = await connected(host)

    let upserted = try await connection.upsertMcpServer(server("s1", "notion", state: .unspecified))
    #expect(upserted.state == .connecting && upserted.name == "notion")
    try await connection.removeMcpServer("s2")
    let login = try await connection.beginMcpLogin(serverID: "s1", redirectPort: 51234)
    #expect(login.flowID == "f1")
    let finished = try await connection.finishMcpLogin(serverID: "s1", flowID: "f1", code: "c", state: "abc", error: "")
    #expect(finished.serverID == "s1")
    _ = try await connection.reconnectMcpServer("s1")
    let tools = try await connection.listChatTools("c1")
    #expect(tools.chatID == "c1")
    try await connection.setToolState(organizationID: "o1", workspaceID: "w1", key: "hub:notion__search", state: .always)
    _ = try await connection.upsertSubAgent(subagent("a1", organization: "o1", family: "claude", name: "quick", prompt: "You list files."))
    try await connection.removeSubAgent("a2")
    let read = try await connection.readSubAgent("a1")
    #expect(read.prompt == "You list files.")
    let registered = try await connection.registerDevice(name: "studio")
    #expect(registered.name == "studio")
    try await connection.unregisterDevice()
    var result = BNDeviceRunResult()
    result.exitCode = 0
    try await connection.answerDeviceRun(requestID: "r1", decision: .runOnce, result: result)
    try await connection.answerDeviceRun(requestID: "r2", decision: .deny, result: nil)
    let ran = try await connection.runDeviceCommand("hostname", cwd: "~", timeoutS: 30)
    #expect(ran.output == "studio\n" && ran.exitCode == 0)

    let bodies = await host.commands.compactMap(\.body)
    #expect(bodies.count == 15)
    guard bodies.count == 15 else { return }
    if case .upsertMcpServer(let upsert) = bodies[0] { #expect(upsert.server.serverID == "s1") } else { Issue.record("0: \(bodies[0])") }
    if case .removeMcpServer(let remove) = bodies[1] { #expect(remove.serverID == "s2") } else { Issue.record("1") }
    if case .beginMcpLogin(let begin) = bodies[2] { #expect(begin.serverID == "s1" && begin.redirectPort == 51234) } else { Issue.record("2") }
    if case .finishMcpLogin(let finish) = bodies[3] {
        #expect(finish.serverID == "s1" && finish.flowID == "f1" && finish.code == "c" && finish.state == "abc" && finish.error.isEmpty)
    } else { Issue.record("3") }
    if case .reconnectMcpServer(let reconnect) = bodies[4] { #expect(reconnect.serverID == "s1") } else { Issue.record("4") }
    if case .listChatTools(let list) = bodies[5] { #expect(list.chatID == "c1") } else { Issue.record("5") }
    if case .setToolState(let set) = bodies[6] {
        #expect(set.organizationID == "o1" && set.workspaceID == "w1" && set.key == "hub:notion__search" && set.state == .always)
    } else { Issue.record("6") }
    if case .upsertSubagent(let upsert) = bodies[7] { #expect(upsert.subagent.subagentID == "a1" && upsert.subagent.prompt == "You list files.") } else { Issue.record("7") }
    if case .removeSubagent(let remove) = bodies[8] { #expect(remove.subagentID == "a2") } else { Issue.record("8") }
    if case .readSubagent(let read) = bodies[9] { #expect(read.subagentID == "a1") } else { Issue.record("9") }
    if case .registerDevice(let register) = bodies[10] { #expect(register.name == "studio") } else { Issue.record("10") }
    if case .unregisterDevice = bodies[11] {} else { Issue.record("11") }
    if case .answerDeviceRun(let answer) = bodies[12] {
        #expect(answer.requestID == "r1" && answer.decision == .runOnce && answer.hasResult && answer.result.exitCode == 0)
    } else { Issue.record("12") }
    if case .answerDeviceRun(let answer) = bodies[13] { #expect(answer.requestID == "r2" && answer.decision == .deny && !answer.hasResult) } else { Issue.record("13") }
    if case .runDeviceCommand(let run) = bodies[14] { #expect(run.command == "hostname" && run.cwd == "~" && run.timeoutS == 30) } else { Issue.record("14") }
    await connection.stop()
}
