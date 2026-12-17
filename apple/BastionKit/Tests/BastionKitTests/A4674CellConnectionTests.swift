import Foundation
import Testing
@testable import BastionKit

@Test func a4674_fullValueCannotReplayOrCrossAReconnect() async throws {
    let host = BastionID.make()
    let request = BNReadDataCell.with {
        $0.workspaceID = BastionID.make()
        $0.connectionID = "local"
        $0.runID = BastionID.make()
        $0.namespace = "public"
        $0.name = "profiles"
        $0.column = "bio"
        $0.key = ["1"]
    }
    var next = request
    next.runID = BastionID.make()
    let result = BNDataResult.with { $0.rows = [.with { $0.cells = [.with { $0.text = "whole"; $0.bytes = 5 }] }] }
    func out(_ body: BNClientMessage.OneOf_Body) throws -> ReplayLine {
        ReplayLine(n: 1, conn: 1, direction: .client, frame: try FrameCodec.encode(BNClientMessage.with { $0.body = body }))
    }
    func back(_ body: BNHostMessage.OneOf_Body) throws -> ReplayLine {
        ReplayLine(n: 2, conn: 1, direction: .host, frame: try FrameCodec.encode(BNHostMessage.with { $0.body = body }))
    }
    let hello = try out(.hello(.with { $0.protocol = Limits.protocolVersion }))
    let welcome = try back(.welcome(.with { $0.protocol = Limits.protocolVersion; $0.hostID = host }))
    let subscribe = try out(.subscribe(.with { $0.handle = 1; $0.stream = StreamName.host.name }))
    let lost = try out(.command(.with { $0.commandID = BastionID.make(); $0.readDataCell = request }))
    let id = BastionID.make()
    let fresh = try out(.command(.with { $0.commandID = id; $0.readDataCell = next }))
    let reply = try back(.commandResult(.with { $0.commandID = id; $0.dataResult = result }))
    let wire = ReplayDialer(connections: [[hello, welcome, subscribe, lost], [hello, welcome, subscribe, fresh, reply, lost]])
    let link = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await link.start()
    defer { Task { await link.stop() } }
    let first = try await ready91(link)
    await #expect(throws: ConnectionError.stopped) { try await link.readDataCell(request, generation: first) }
    let current = try await ready91(link)
    try #require(current != first)
    await #expect(throws: ConnectionError.stopped) { try await link.readDataCell(request, generation: first) }
    let value = try await link.readDataCell(next, generation: current)
    #expect(value == result)
    let commands = try await wire.clientFramesByConnection().map { frames in
        try frames.compactMap { packet -> BNCommand.OneOf_Body? in
            guard case .message(let frame) = try FrameCodec.decodeFromClient(packet),
                  case .command(let command) = frame.body else { return nil }
            return command.body
        }
    }
    #expect(commands == [[.readDataCell(request)], [.readDataCell(next)]])
    #expect(await wire.allMismatches().isEmpty)
}
