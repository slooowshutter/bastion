import SwiftUI
import Testing
#if os(macOS)
import AppKit
#endif
@testable import BastionKit
@testable import BastionPhoneUI

/// Hold just Chief's replies, independently of the real host stream.
private actor ChiefReplies {
    private(set) var requests: [(String, BNAnswerChiefItem)] = []
    func hold(_ id: String, _ answer: BNAnswerChiefItem) { requests.append((id, answer)) }
}

private struct ChiefDialer: TransportDialer {
    let host: PhoneTestHost
    let replies: ChiefReplies
    var endpoint: URL? { phoneTestURL }
    func dial() async throws -> any Transport {
        Link(inner: try await PhoneTestDialer(host: host).dial(), replies: replies)
    }

    struct Link: Transport {
        let inner: any Transport
        let replies: ChiefReplies
        func send(_ frame: Data) async throws {
            if case .message(let message) = try FrameCodec.decodeFromClient(frame),
               case .command(let command)? = message.body, case .answerChiefItem(let answer)? = command.body {
                await replies.hold(command.commandID, answer)
            } else {
                try await inner.send(frame)
            }
        }
        func receive() async throws -> Data? { try await inner.receive() }
        func close() async { await inner.close() }
    }
}

@MainActor private struct ChiefScene {
    let host: PhoneTestHost
    let model: PhoneModel
    let replies: ChiefReplies
    let keys: MemoryDeviceKeys
    let answers = NeedsYouAnswers()
    var receipt: UUID? { answers.confirmedChief(in: model) }
    var values: NeedsYouValues {
        NeedsYouValues.of(hosts: model.hosts, facts: [:], answers: answers.state, now: Date(), model: model)
    }

    func send(_ item: BNChiefItem, note: String = "") async throws {
        let card = try #require(values.chief.first { $0.item == item })
        let before = await replies.requests.count
        let choice = try #require(item.choices.first?.choiceID)
        for _ in 0..<2 { answers.answerChief(card, choiceID: choice, note: note, model: model) }
        await phoneEventually("Chief got the answer") { await replies.requests.count > before }
        #expect(receipt == nil)
    }

    func post(_ item: BNChiefItem) async throws {
        try await host.pushHostEvent(.with { $0.chiefItemUpserted = item })
        let seq = await host.hostSeq
        await phoneEventually("Chief updated") { model.hosts.first?.host.seq == seq }
    }

    func reply(_ index: Int, refused: Bool = false, change: (inout BNChiefItem) -> Void = { _ in }) async throws {
        let requests = await replies.requests
        try #require(requests.indices.contains(index))
        let (id, answer) = requests[index]
        var item = try #require(ChiefSamples.items().first { $0.itemID == answer.itemID })
        item.choiceID = answer.choiceID
        item.note = answer.note
        item.answeredMs = ChiefSamples.nowMs
        change(&item)
        var message = BNHostMessage()
        message.commandResult.commandID = id
        if refused { message.commandResult.error.code = .failedPrecondition }
        else { message.commandResult.chiefItem = item }
        try await host.push(message)
        await phoneEventually("answer finished") {
            !answers.state.chiefSending.keys.contains { $0.itemID == answer.itemID }
        }
    }
}

@MainActor private func withChief(_ body: @MainActor (ChiefScene) async throws -> Void) async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    var snapshot = phoneSnapshot()
    snapshot.chiefItems = ChiefSamples.items()
    await host.set(snapshot: snapshot)
    let replies = ChiefReplies()
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in ChiefDialer(host: host, replies: replies) },
        hasTailnet: { true }, timing: phoneTestTiming)
    let scene = ChiefScene(host: host, model: model, replies: replies, keys: keys)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("current Chief items") { scene.values.chief.first?.receiptSource != nil }
    scene.answers.testVisit(true)
    do { try await body(scene) }
    catch {
        await model.stop()
        throw error
    }
    await model.stop()
}

@MainActor @Test func a4197_onlyAnAcceptedAnswerProducesAPrivateDismissibleReceipt() async throws {
    try await withChief { scene in
        var question = ChiefSamples.items()[0]
        try await scene.send(question, note: "  Private wording  ")
        question.answeredMs = ChiefSamples.nowMs
        try await scene.post(question)
        #expect(scene.receipt == nil)
        try await scene.reply(0)
        let id = try #require(scene.receipt)
        #expect(await scene.replies.requests.count == 1)
        let response = NeedsYouResponse.chiefAnswer(scene.answers, id: id)
        #expect(response.response == "Answer sent to Chief")
        #if os(macOS)
        let notifier = LocalNotifier(model: scene.model, bundleIdentifier: nil, makeCenter: { nil })
        let page = NeedsYouScreen(values: scene.values, answers: scene.answers, approvalSource: notifier)
            .environment(\.scenePhase, .active)
        let (window, view) = PhoneSnapshot.laidOutView(of: page, dynamicTypeSize: PhoneTheme.largestTextSize)
        defer { window.orderOut(nil) }
        let button = try #require(a3012Nodes(view).first { $0.id == "needsYou.response" })
        let label = try #require(button.object.accessibilityLabel?() ?? nil)
        #expect(label.contains("Answer sent to Chief"))
        #expect(!label.contains("Private") && !label.contains(question.title))
        #expect(button.press())
        #else
        response.response = nil
        #endif
        #expect(scene.receipt == nil)
        try await scene.send(ChiefSamples.items()[1])
        try await scene.reply(1)
        scene.answers.dismissChiefReceipt(id)
        #expect(scene.receipt != nil && scene.receipt != id)
    }
}

@MainActor @Test func a4197_anAnswerElsewhereAndAnOrdinaryFailureStayDistinct() async throws {
    try await withChief { scene in
        var question = ChiefSamples.items()[0]
        try await scene.send(question)
        question.answeredMs = ChiefSamples.nowMs
        try await scene.post(question)
        try await scene.reply(0, refused: true)
        #expect(scene.receipt == nil && scene.answers.state.chiefFailed.isEmpty)
        #expect(!scene.values.chief.contains { $0.item.itemID == question.itemID })
        try await scene.send(ChiefSamples.items()[1])
        try await scene.reply(1, refused: true)
        #expect(scene.receipt == nil && scene.answers.state.chiefFailed.count == 1)
        try await scene.send(ChiefSamples.items()[1], note: "é")
        try await scene.reply(2) { $0.note = "e\u{301}" }
        #expect(scene.receipt == nil)
    }
}

@MainActor @Test func a4197_latestVisitAndOriginalQuestionOnly() async throws {
    try await withChief { scene in
        let items = ChiefSamples.items()
        try await scene.send(items[0])
        try await scene.send(items[1])
        try await scene.reply(1, refused: true)
        try await scene.reply(0)
        #expect(scene.receipt == nil)
        try await scene.send(items[1])
        scene.answers.testVisit(false)
        scene.answers.testVisit(true)
        try await scene.reply(2)
        #expect(scene.receipt == nil)
        try await scene.send(items[2])
        var replacement = items[2]
        replacement.body += " updated"
        try await scene.post(replacement)
        try await scene.reply(3)
        #expect(scene.receipt == nil)
    }
}

@MainActor @Test func a4197_sameMacReconnectAndNewPairingRetireTheReceipt() async throws {
    try await withChief { scene in
        var record = try #require(scene.model.hosts.first?.record)
        let first = try #require(scene.model.connection(ofRecord: record.id))
        try await scene.send(ChiefSamples.items()[0])
        try await scene.reply(0)
        try #require(scene.receipt != nil)
        await scene.host.dropAll()
        await phoneEventually("same connection rejoined") { scene.values.chief.first?.receiptSource?.source.generation == 2 }
        #expect(first === scene.model.connection(ofRecord: record.id))
        #expect(scene.receipt == nil)
        try await scene.send(ChiefSamples.items()[1])
        try await scene.reply(1)
        try #require(scene.receipt != nil)
        let original = try scene.keys.publicKey(account: record.id)
        let key = try #require(original)
        record.deviceID = BastionID.make()
        await scene.host.register(deviceID: record.deviceID, key: key)
        scene.model.add(record)
        await phoneEventually("new pairing") { scene.values.chief.first?.receiptSource?.device == record.deviceID }
        #expect(scene.receipt == nil)
        #expect(await scene.replies.requests.count == 2)
    }
}
