import Foundation
import Testing
@testable import BastionKit

private func turn28(_ outcome: String = "completed") throws -> AgentTurnCalls.Request {
    let chat = BNChat.with {
        $0.chatID = BastionID.make()
        $0.workspaceID = BastionID.make()
        $0.createdMs = 30
    }
    let scope = try #require(AgentTurnReport.Request(chat: chat, fromMs: 1, toMs: 100))
    let row = BNUsageRow.with {
        $0.chatID = chat.chatID
        $0.turnID = "caf\u{e9}"
        $0.keys = [chat.workspaceID, chat.chatID + "/" + $0.turnID, outcome, "missing", "missing"]
        $0.turns = 1
        $0.tsMs = 80
    }
    let report = try #require(AgentTurnReport(.with { $0.rows = [row] }, request: scope, hostID: BastionID.make()))
    return try #require(AgentTurnCalls.Request(turn: report.turns[0], in: report))
}

@Test func a3828_exactTurnOnlyEvenWhenAnotherIDLooksTheSame() throws {
    let request = try turn28()
    let target = try #require(AgentTurnPreview.target(request))
    #expect(target.usageMs == 80 && target.chatCreatedMs == 30 && target.outcome == .completed)
    #expect(try AgentTurnPreview.target(turn28("unknown")) == nil)
    #expect(try AgentTurnPreview.target(turn28("max_turns"))?.outcome == .maxTurns)
    #expect(try AgentTurnPreview.target(turn28("interrupted"))?.outcome == .interrupted)
    for i in 0...8 {
        var page = BNTurnPreview()
        page.target = target
        switch i {
        case 0: page.target.workspaceID = BastionID.make()
        case 1: page.target.chatID = BastionID.make()
        case 2: page.target.chatCreatedMs += 1
        case 3: page.target.usageMs += 1
        case 4: page.target.turnID = "cafe\u{301}"
        case 5: page.target.outcome = .failed
        case 6: page.failure = "Unexpected"
        case 7: page.failureCut = true
        default: page.clearTarget()
        }
        #expect(AgentTurnPreview(page, request: request) == nil)
    }
}

@Test func a3828_displayHidesSensitiveFieldsAndPreservesCutState() throws {
    let request = try turn28("failed")
    var page = BNTurnPreview()
    page.target = try #require(AgentTurnPreview.target(request))
    page.prompt = "Check formatting"
    page.promptCut = true
    page.failure = "Authorization: confidential"
    page.response = "Read .env before continuing"
    let preview = try #require(AgentTurnPreview(page, request: request))
    #expect(preview.prompt.text == page.prompt && preview.prompt.cut)
    #expect(preview.response.text == "Sensitive content hidden.")
    #expect(preview.failure?.text == "Sensitive content hidden.")
    page.failure = ""
    page.response = String(repeating: "à", count: Limits.promptPreviewMaxBytes / 2)
    #expect(AgentTurnPreview(page, request: request)?.failure?.text == "")
    page.response.append("x")
    #expect(AgentTurnPreview(page, request: request) == nil)
}

private actor PreviewWire28: Transport, TransportDialer {
    let host: String
    let inbox = AsyncStream<Data>.makeStream()
    private(set) var requests = [BNReadTurnPreview]()

    init(host: String) { self.host = host }
    func dial() -> any Transport { self }
    func close() async { inbox.continuation.finish() }
    func receive() async throws -> Data? {
        var reader = inbox.stream.makeAsyncIterator()
        return await reader.next()
    }

    func send(_ frame: Data) async throws {
        guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else {
            Issue.record("Unexpected transport message")
            inbox.continuation.finish()
            return
        }
        var response = BNHostMessage()
        switch packet.body {
        case .hello:
            response.welcome.protocol = Limits.protocolVersion
            response.welcome.hostID = host
        case .ping(let ping): response.pong.nonce = ping.nonce
        case .command(let command):
            guard case .readTurnPreview(let request) = command.body else {
                Issue.record("Unexpected command")
                inbox.continuation.finish()
                return
            }
            requests.append(request)
            response.commandResult.commandID = command.commandID
            switch requests.count {
            case 1:
                response.commandResult.error.code = .invalidArgument
                response.commandResult.error.message = "Private error"
            case 2:
                response.commandResult.turnPreview.target = request
                response.commandResult.turnPreview.target.usageMs += 1
            default:
                response.commandResult.turnPreview.target = request
                response.commandResult.turnPreview.response = "Formatting checked"
            }
        default: return
        }
        inbox.continuation.yield(try FrameCodec.encode(response))
    }
}

@Test func a3828_readIsIsolatedToTheSelectedMacAndDoesNotReplay() async throws {
    let request = try turn28()
    let host = PreviewWire28(host: request.hostID)
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    func read(_ pin: String, _ epoch: Int) async throws -> AgentTurnPreview {
        try await client.agentTurnPreview(request, generation: epoch, expectedHostID: pin)
    }
    await #expect(throws: ConnectionError.stopped) { try await read(request.hostID, generation - 1) }
    await #expect(throws: ConnectionError.stopped) { try await read("another", generation) }
    #expect(await host.requests.isEmpty)
    do {
        _ = try await read(request.hostID, generation)
        Issue.record("Unsupported host was accepted")
    } catch let error as CommandError {
        #expect(error.code == .invalidArgument && !error.message.contains("Private"))
    }
    #expect(await host.requests.count == 1)
    await #expect(throws: CommandError.self) { try await read(request.hostID, generation) }
    let preview = try await read(request.hostID, generation)
    #expect(preview.request == request && preview.response.text == "Formatting checked")
    let target = try #require(AgentTurnPreview.target(request))
    #expect(await host.requests == Array(repeating: target, count: 3))
}
