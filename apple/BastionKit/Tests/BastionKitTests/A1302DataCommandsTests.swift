import Foundation
import Testing

@testable import BastionKit

/// One connection. Record the commands after they cross the wire and
/// answer each in order, even a command that should never have been sent.
private actor DataHost: TransportDialer, Transport {
    let version: UInt32
    let answers: [BNCommandResult.OneOf_Result]
    private let replies = AsyncStream<Data>.makeStream()
    private(set) var commands: [BNCommand.OneOf_Body] = []

    init(version: UInt32 = 2, answers: [BNCommandResult.OneOf_Result] = []) {
        self.version = version
        self.answers = answers
    }

    func dial() -> any Transport { self }

    func send(_ frame: Data) throws {
        guard case .message(let request) = try FrameCodec.decodeFromClient(frame) else { return }
        var reply = BNHostMessage()
        switch request.body {
        case .hello:
            reply.welcome.protocol = version
        case .ping(let ping):
            reply.pong.nonce = ping.nonce
        case .subscribe(let subscription):
            reply.resumeReset.handle = subscription.handle
            reply.resumeReset.reason = .snapshotOnly
            reply.resumeReset.host.seq = 0
        case .command(let command):
            reply.commandResult.commandID = command.commandID
            reply.commandResult.result = answers.indices.contains(commands.count) ? answers[commands.count] : .done(BNDone())
            if let body = command.body { commands.append(body) }
        default:
            return
        }
        replies.continuation.yield(try FrameCodec.encode(reply))
    }

    func receive() async -> Data? {
        var iterator = replies.stream.makeAsyncIterator()
        return await iterator.next()
    }

    func close() { replies.continuation.finish() }

    func connect() async throws -> Connection {
        let connection = Connection(dialer: self, credentials: Credentials(deviceID: "test", token: "", build: "test"))
        await connection.start()
        for await event in connection.events {
            if case .state(.ready) = event { return connection }
            if case .state(.disconnected) = event { break }
        }
        await connection.stop()
        throw ConnectionError.badHandshake
    }
}

@Test func a1302_dataRequestsReachTheHostAndReturnItsAnswers() async throws {
    let workspace = BastionID.make()
    let database = BNDataConnection.with { $0.connectionID = "0123456789abcdef" }
    let list = BNDataConnectionList.with { $0.connections = [database] }
    let schema = BNDataSchema.with { $0.server = "PostgreSQL 16" }
    let structure = BNDataStructure.with { $0.object.name = "profiles" }
    let page = BNDataResult.with { $0.more = true }
    let query = BNDataResult.with { $0.error.message = "Missing column" }
    let row = BNDataRow.with { $0.cells = [BNDataCell.with { $0.text = "full value" }] }
    let cell = BNDataResult.with { $0.rows = [row] }
    let host = DataHost(answers: [
        .dataConnections(list), .dataSchema(schema), .dataStructure(structure),
        .dataResult(page), .dataResult(query), .dataResult(cell), .done(BNDone()),
    ])
    let connection = try await host.connect()
    let find = BNListDataConnections.with { $0.workspaceID = workspace }
    let browse = BNReadDataSchema.with {
        $0.workspaceID = workspace
        $0.connectionID = database.connectionID
        $0.refresh = true
    }
    let describe = BNReadDataStructure.with {
        $0.workspaceID = workspace
        $0.connectionID = database.connectionID
        $0.namespace = "public"
        $0.name = "profiles"
    }
    let read = BNReadDataRows.with {
        $0.workspaceID = workspace
        $0.connectionID = database.connectionID
        $0.runID = BastionID.make()
        $0.namespace = describe.namespace
        $0.name = describe.name
        $0.sortColumn = "id"
        $0.descending = true
        $0.filters = [BNDataFilter.with {
            $0.column = "bio"
            $0.op = .contains
            $0.value = "value"
        }]
        $0.offset = 7
    }
    let run = BNRunDataQuery.with {
        $0.workspaceID = workspace
        $0.connectionID = database.connectionID
        $0.runID = BastionID.make()
        $0.sql = " SELECT missing FROM profiles "
    }
    let full = BNReadDataCell.with {
        $0.workspaceID = workspace
        $0.connectionID = database.connectionID
        $0.runID = BastionID.make()
        $0.namespace = describe.namespace
        $0.name = describe.name
        $0.column = "bio"
        $0.key = ["42"]
    }
    let stop = BNStopDataRun.with { $0.runID = full.runID }

    #expect(try await connection.listDataConnections(find) == list)
    #expect(try await connection.readDataSchema(browse) == schema)
    #expect(try await connection.readDataStructure(describe) == structure)
    #expect(try await connection.readDataRows(read) == page)
    #expect(try await connection.runDataQuery(run) == query)
    #expect(try await connection.readDataCell(full) == cell)
    try await connection.stopDataRun(stop)
    #expect(await host.commands == [
        .listDataConnections(find), .readDataSchema(browse), .readDataStructure(describe),
        .readDataRows(read), .runDataQuery(run), .readDataCell(full), .stopDataRun(stop),
    ])
    await connection.stop()
}

@Test func a1302_protocolOneRefusesAllDataCommandsLocally() async throws {
    let host = DataHost(version: 1)
    let connection = try await host.connect()
    let refusal = CommandError(code: .invalidArgument, message: "This command needs protocol 2.")
    await #expect(throws: refusal) { try await connection.listDataConnections(.init()) }
    await #expect(throws: refusal) { try await connection.readDataSchema(.init()) }
    await #expect(throws: refusal) { try await connection.readDataStructure(.init()) }
    await #expect(throws: refusal) { try await connection.readDataRows(.init()) }
    await #expect(throws: refusal) { try await connection.runDataQuery(.init()) }
    await #expect(throws: refusal) { try await connection.readDataCell(.init()) }
    await #expect(throws: refusal) { try await connection.stopDataRun(.init()) }
    #expect(await host.commands.isEmpty)
    await connection.stop()
}

@Test func a1302_commandErrorsKeepTheirCauseAndWrongAnswersThrow() async throws {
    var error = BNError()
    error.code = .toolFailed
    error.message = "Database unavailable"
    let host = DataHost(answers: [.error(error), .dataResult(BNDataResult())])
    let connection = try await host.connect()
    await #expect(throws: CommandError(code: error.code, message: error.message)) {
        try await connection.readDataSchema(.init())
    }
    await #expect(throws: Connection.otherKind) { try await connection.stopDataRun(.init()) }
    await connection.stop()
}

@Test func a1302_countQuotesEachIdentifierSeparately() {
    #expect(Connection.quotedDataName("a\"b") == "\"a\"\"b\"")
    #expect(Connection.quotedDataName("a\"\u{301}") == "\"a\"\"\u{301}\"")
    #expect(Connection.dataCountSQL(namespace: "my\"schema", name: "dot.name\"") ==
        "SELECT count(*) FROM \"my\"\"schema\".\"dot.name\"\"\"")
}
