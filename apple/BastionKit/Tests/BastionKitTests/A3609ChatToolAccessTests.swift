import Testing
import Foundation
@testable import BastionKit

private func tool09(_ name: String, origin: BNToolOrigin = .builtIn, server: String = "") -> BNToolEntry {
    .with {
        $0.name = name
        $0.origin = origin
        $0.server = server
        $0.key = origin == .builtIn || origin == .agentMcp ? "builtin:claude:\(name)" : "hub:\(name)"
        $0.scope = .workspace
        $0.state = .on
        $0.offered = true
    }
}

@Test func a3609_serverSettingsAreNotToolsAndAnOffToolIsNotAccess() throws {
    var tools = BNChatTools()
    tools.chatID = "chat"
    tools.builtinKnown = true
    var read = tool09("Read")
    read.locked = true
    var edit = tool09("Edit")
    edit.state = .off
    edit.nextPrompt = true
    let workspace = tool09("workspace_info", origin: .engine)
    var head = tool09("Calendar", origin: .outside, server: "Calendar")
    head.key = "server:Calendar"
    var ask = tool09("day", origin: .outside, server: "Calendar")
    ask.asks = true
    var down = tool09("list", origin: .outside, server: "Calendar")
    down.offered = false
    var excluded = tool09("excluded", origin: .outside, server: "Calendar")
    excluded.key = ""
    excluded.offered = false
    excluded.locked = true
    tools.tools = [read, edit, workspace, head, ask, down, excluded]
    let access = try #require(ChatToolAccess(tools, chatID: "chat"))
    #expect(access.rows.map(\.available) == [true, false, true, true, false, false])
    #expect(access.rows.map(\.name) == ["Read", "Edit", "workspace_info", "day", "list", "excluded"])
    #expect(access.rows[1].status.hasPrefix("Off") && access.rows[1].status.contains("next prompt"))
    #expect(access.rows[3].source.contains("Calendar") && access.rows[3].status == "Asks before use")
    #expect(!access.incomplete && access.summary == "3 of 6 listed tools available.")
    #expect(ChatToolAccess(tools, chatID: "other") == nil)
    tools.cut = true
    #expect(ChatToolAccess(tools, chatID: "chat")?.incomplete == true)
}

@Test func a3609_unverifiedOrHiddenRowsNeverCountAsAvailable() throws {
    var tools = BNChatTools()
    tools.chatID = "chat"
    var unknown = tool09("MadeUp")
    unknown.origin = .UNRECOGNIZED(100)
    var conflict = tool09("Edit")
    conflict.key = "builtin:claude:Read"
    var hidden = tool09("email", origin: .agentMcp, server: "server\nname")
    hidden.why = "arbitrary host message"
    hidden.description_p = "untrusted description"
    tools.tools = [tool09("Read"), conflict, unknown, hidden, tool09("file://untrusted"), tool09("foo"), tool09("foo")]
    var emptyFamily = tool09("Search")
    emptyFamily.key = "builtin::Search"
    var emptyHub = tool09("workspace_info", origin: .engine)
    emptyHub.key = "hub:"
    tools.tools += [emptyFamily, emptyHub, tool09("/untrusted/path"), tool09("list", origin: .outside, server: #"C:\untrusted"#)]
    let access = try #require(ChatToolAccess(tools, chatID: "chat"))
    #expect(access.incomplete && !access.rows.contains { $0.available })
    #expect(access.summary.contains("Built-in tools"))
    let text = String(describing: access)
    for invalid in ["arbitrary", "untrusted", "server\nname"] { #expect(!text.contains(invalid)) }
    #expect(ChatToolAccess(tools, chatID: "") == nil)
}

private actor AccessHost09: TransportDialer {
    private(set) var requests: [String] = []
    func dial() -> any Transport { Wire(host: self) }
    private func received(_ chat: String) -> Int {
        requests.append(chat)
        return requests.count
    }

    private struct Wire: Transport {
        let host: AccessHost09
        let inbound = AsyncStream<Data>.makeStream()

        func receive() async throws -> Data? {
            var stream = inbound.stream.makeAsyncIterator()
            return await stream.next()
        }

        func close() async { inbound.continuation.finish() }

        func send(_ frame: Data) async throws {
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
            var answer = BNHostMessage()
            switch packet.body {
            case .hello: answer.welcome.protocol = Limits.protocolVersion
            case .ping(let ping): answer.pong.nonce = ping.nonce
            case .command(let command):
                guard case .listChatTools(let request) = command.body else {
                    Issue.record("Unexpected tool command")
                    inbound.continuation.finish()
                    return
                }
                let index = await host.received(request.chatID)
                if index == 3 { inbound.continuation.finish(); return }
                answer.commandResult.commandID = command.commandID
                answer.commandResult.chatTools = .with {
                    $0.chatID = index == 2 ? "another" : request.chatID
                    $0.builtinKnown = true
                    $0.tools = [tool09("Read")]
                }
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(answer))
        }
    }
}

@Test func a3609_onlyTheSelectedChatOnTheSameConnectionCanReportAccess() async throws {
    let host = AccessHost09()
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    let generation = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) {
        try await ChatToolAccess.read(chatID: "chat", on: client, generation: generation + 1)
    }
    #expect(await host.requests.isEmpty)
    let first = try await ChatToolAccess.read(chatID: "chat", on: client, generation: generation)
    #expect(first.rows.first?.name == "Read")
    await #expect(throws: CommandError.self) {
        try await ChatToolAccess.read(chatID: "chat", on: client, generation: generation)
    }
    // Ordinary read commands can be reissued on a reconnect. Never display
    // the result of that later connection as the original chat's snapshot.
    await #expect(throws: ConnectionError.stopped) {
        try await ChatToolAccess.read(chatID: "chat", on: client, generation: generation)
    }
    let fresh = try #require(await client.chatActionGeneration)
    #expect(fresh != generation)
    let latest = try await ChatToolAccess.read(chatID: "chat", on: client, generation: fresh)
    #expect(latest == first)
    await client.stop()
}
