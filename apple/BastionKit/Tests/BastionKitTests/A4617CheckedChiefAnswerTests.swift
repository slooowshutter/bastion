import Foundation
import Testing
@testable import BastionKit

private typealias Checked4617 = CheckedChiefAnswer

private func item4617(_ kind: BNChiefItemKind = .question) -> BNChiefItem {
    var item = BNChiefItem()
    item.itemID = BastionID.make()
    item.threadID = BastionID.make()
    item.workspaceID = BastionID.make()
    item.title = "Private review"
    item.body = "Café"
    item.createdMs = 100
    item.kind = kind
    let ids: [String]
    switch kind {
    case .result:
        ids = ["right", "wrong"]
        item.decisions = [.with { $0.question = "Café"; $0.answer = "Yes"; $0.atMs = 10 }]
        item.cost = "One turn"
        item.pullRequestURL = "https://example.invalid"
    case .test:
        ids = ["works", "does_not_work"]
        item.planID = BastionID.make()
        item.laneID = BastionID.make()
    default:
        ids = ["1", "2"]
    }
    item.choices = ids.map { id in .with { $0.choiceID = id; $0.label = "Choice \(id)" } }
    return item
}

private func echo4617(_ request: BNAnswerCurrentChiefItem) -> BNChiefItem {
    var item = request.expectedItem
    item.answeredMs = item.createdMs + 1
    item.choiceID = request.answer.choiceID
    item.note = request.answer.note
    return item
}

@Test func a4617_theCapabilityIsReplacedWithEverySnapshot() {
    var work = WorkState()
    for supported in [true, false] {
        var host = BNHostMessage()
        host.resumeReset.host.snapshot.supportsCheckedChiefAnswers = supported
        #expect(WorkStore.reduce(&work, host))
        #expect(work.supportsCheckedChiefAnswers == supported)
    }
}

@Test func a4617_onlyCompleteUnambiguousOpenItemsCanBeAnswered() throws {
    let unknown = try BNChiefItem(serializedBytes: [UInt8(0xf8), 0x7f, 0x01]).unknownFields
    let invalid: [(inout BNChiefItem) -> Void] = [
        { $0.kind = .unspecified }, { $0.kind = .UNRECOGNIZED(30) }, { $0.answeredMs = 1 },
        { $0.note = "old" }, { $0.choiceID = "right" }, { $0.itemID = "" }, { $0.threadID = "abc" },
        { $0.workspaceID = "bad" }, { $0.createdMs = 0 }, { $0.createdMs = .max },
        { $0.title = " " }, { $0.body = String(repeating: "é", count: Limits.chiefTextMaxBytes) },
        { $0.unknownFields = unknown }, { $0.choices[0].unknownFields = unknown },
        { $0.decisions[0].unknownFields = unknown }, { $0.decisions[0].atMs = 0 }, { $0.decisions[0].atMs = .max },
        { $0.choices.removeLast() }, { $0.choices[0].choiceID = "wrong" }, { $0.choices[0].label = "\n" },
        { $0.choices[0].label = "Café"; $0.choices[1].label = "Cafe\u{301}" }
    ]
    for change in invalid {
        var item = item4617(.result)
        change(&item)
        #expect(!Checked4617.eligible(item))
        #expect(Checked4617.request(item, choiceID: "right", note: "") == nil)
    }
    var question = item4617()
    question.workspaceID = ""
    question.choices = (0...Limits.chiefChoicesMax).map { index in
        .with { $0.choiceID = "\(index)"; $0.label = "Choice \(index)" }
    }
    #expect(!Checked4617.eligible(question))
    question.choices.removeLast()
    #expect(Checked4617.eligible(question))
    question.choices[0].choiceID = "Café"
    #expect(Checked4617.request(question, choiceID: "Cafe\u{301}", note: "") == nil)
    question.choices = []
    #expect(Checked4617.request(question, choiceID: "", note: " \n") == nil)
    let limit = String(repeating: "x", count: Limits.chiefTextMaxBytes)
    #expect(Checked4617.request(question, choiceID: "", note: limit)?.answer.note == limit)
    #expect(Checked4617.request(question, choiceID: "", note: limit + "x") == nil)
}

@Test(arguments: [BNChiefItemKind.result, .test])
func a4617_negativeAnswersNeedANoteAndOnlyExactReceiptsCount(_ kind: BNChiefItemKind) throws {
    let item = item4617(kind)
    let choice = item.choices[1].choiceID
    #expect(Checked4617.request(item, choiceID: "", note: "Explain") == nil)
    #expect(Checked4617.request(item, choiceID: choice, note: "\t \n") == nil)
    let request = try #require(Checked4617.request(item, choiceID: choice, note: "\n Café \t"))
    #expect(request.answer.note == "Café")
    let reply = echo4617(request)
    #expect(Checked4617.accepts(reply, for: request))
    let unknown = try BNChiefItem(serializedBytes: [UInt8(0xf8), 0x7f, 0x01]).unknownFields
    let replacements: [(inout BNChiefItem) -> Void] = [
        { $0.body = "Cafe\u{301}" }, { $0.note = "Cafe\u{301}" }, { $0.planID = BastionID.make() },
        { $0.laneID = BastionID.make() }, { $0.choiceID = "other" }, { $0.choices.reverse() },
        { $0.answeredMs = .max }, { $0.answeredMs = item.createdMs - 1 }, { $0.unknownFields = unknown },
        { $0.choices[0].unknownFields = unknown }, { $0.choices[0].label = "Changed" },
        { $0.cost += "!" }, { $0.pullRequestURL += "!" }
    ]
    for replace in replacements {
        var stale = reply
        replace(&stale)
        #expect(!Checked4617.accepts(stale, for: request))
    }
    if kind == .result {
        var stale = reply
        stale.decisions[0].question = "Cafe\u{301}"
        #expect(stale == reply)
        #expect(!Checked4617.accepts(stale, for: request))
    }
}

@Test func a4617_diagnosticsCannotExposeTheQuestionOrNote() throws {
    let item = item4617()
    let request = try #require(Checked4617.request(item, choiceID: "1", note: "Private note"))
    let reply = echo4617(request)
    let command = BNCommand.with { $0.answerCurrentChiefItem = request }
    let client = BNClientMessage.with { $0.command = command }
    let result = BNCommandResult.with { $0.chiefItem = reply }
    let host = BNHostMessage.with { $0.commandResult = result }
    let envelopes: [Any] = [request, command, client, command.body as Any, client.body as Any, reply, result, host,
                            result.result as Any, host.body as Any]
    for value in envelopes {
        var text = ""
        dump(value, to: &text)
        text += String(describing: value) + String(reflecting: value)
        if text.contains(item.itemID) || text.contains(item.title) || text.contains(reply.note) {
            Issue.record("Chief content appeared in diagnostics")
        }
    }
}

@Test(arguments: [Limits.protocolVersionMin, Limits.protocolVersion])
func a4617_aCheckedAnswerIsBoundToItsMacAndNeverRetriedOrDowngraded(_ version: UInt32) async throws {
    let host = BastionID.make()
    let request = try #require(Checked4617.request(item4617(), choiceID: "1", note: "Accept"))
    let reply = echo4617(request)
    let unknown = try BNCommandResult(serializedBytes: [UInt8(0xf8), 0x7f, 0x01]).unknownFields
    func send(_ body: BNClientMessage.OneOf_Body) throws -> ReplayLine {
        .init(n: 1, conn: 1, direction: .client, frame: try FrameCodec.encode(BNClientMessage.with { $0.body = body }))
    }
    func receive(_ body: BNHostMessage.OneOf_Body) throws -> ReplayLine {
        .init(n: 2, conn: 1, direction: .host, frame: try FrameCodec.encode(BNHostMessage.with { $0.body = body }))
    }
    let start = try [
        send(.hello(.with { $0.protocol = Limits.protocolVersion })),
        receive(.welcome(.with { $0.protocol = version; $0.hostID = host })),
        send(.subscribe(.with { $0.handle = 1; $0.stream = StreamName.host.name }))
    ]
    let id = BastionID.make()
    let checked = try send(.command(.with { $0.commandID = id; $0.answerCurrentChiefItem = request }))
    let legacy = try send(.command(.with { $0.commandID = id; $0.answerChiefItem = request.answer }))
    let refused = try receive(.commandResult(.with {
        $0.commandID = id
        $0.error.code = .failedPrecondition
        $0.error.message = request.expectedItem.title
    }))
    let replaced = try receive(.commandResult(.with {
        $0.commandID = id
        $0.chiefItem = reply
        $0.chiefItem.body = "Cafe\u{301}"
    }))
    let dirty = try receive(.commandResult(.with { $0.commandID = id; $0.chiefItem = reply; $0.unknownFields = unknown }))
    let success = try receive(.commandResult(.with { $0.commandID = id; $0.chiefItem = reply }))
    let wire = ReplayDialer(connections: [
        start + [checked], start + [checked, refused, checked, replaced, checked, dirty, checked, success, legacy],
        start + [legacy, success, legacy]
    ])
    let client = Connection(dialer: wire, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    func commands() async throws -> [BNCommand] {
        try await wire.clientFramesByConnection().joined().compactMap { frame in
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame),
                  case .command(let command) = packet.body else { return nil }
            return command
        }
    }
    func answer(_ generation: Int) async throws -> BNChiefItem {
        try await client.answerCurrentChiefItem(request, generation: generation, expectedHostID: host)
    }
    func original(_ generation: Int) async throws -> BNChiefItem {
        try await client.answerChiefItem(request.answer, generation: generation, expectedHostID: host)
    }
    await #expect(throws: CommandError.self) { try await client.run(.answerCurrentChiefItem(request)) }
    await #expect(throws: ConnectionError.stopped) {
        try await client.answerCurrentChiefItem(request, generation: generation, expectedHostID: BastionID.make())
    }
    if version != Limits.protocolVersion {
        await #expect(throws: CommandError.self) { try await answer(generation) }
        await #expect(throws: CommandError.self) { try await original(generation) }
        #expect(try await commands().isEmpty)
        return
    }
    let mutations: [(inout BNAnswerCurrentChiefItem) -> Void] = [
        { $0.unknownFields = unknown }, { $0.answer.unknownFields = unknown }, { $0.expectedItem.unknownFields = unknown },
        { $0.answer.itemID = BastionID.make() }, { $0.answer.note += " " }, { $0.clearExpectedItem() }, { $0.clearAnswer() }
    ]
    for mutate in mutations {
        var bad = request
        mutate(&bad)
        await #expect(throws: CommandError.self) {
            try await client.answerCurrentChiefItem(bad, generation: generation, expectedHostID: host)
        }
    }
    #expect(try await commands().isEmpty)
    await #expect(throws: ConnectionError.stopped) { try await answer(generation) }
    let next = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await answer(generation) }
    do {
        _ = try await answer(next)
        Issue.record("A refused answer was accepted")
    } catch let error as CommandError {
        #expect(error.code == .failedPrecondition)
        #expect(!error.message.contains(request.expectedItem.title))
    }
    for _ in [replaced, dirty] {
        await #expect(throws: CommandError.self) { try await answer(next) }
    }
    #expect(try await answer(next) == reply)
    await #expect(throws: ConnectionError.stopped) { try await original(next) }
    let last = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) { try await original(next) }
    #expect(try await original(last) == reply)
    let sent = try await commands()
    #expect(sent.count == 7 && Set(sent.map(\.commandID)).count == sent.count)
    #expect(sent.prefix(5).allSatisfy { $0.body == .answerCurrentChiefItem(request) })
    #expect(sent.suffix(2).allSatisfy { $0.body == .answerChiefItem(request.answer) })
    #expect(await wire.allMismatches().isEmpty)
}
