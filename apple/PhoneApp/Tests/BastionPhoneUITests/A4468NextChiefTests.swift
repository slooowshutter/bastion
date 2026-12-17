import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

/// Deliver Chief's host update separately from the command result.
private struct A4468Dialer: TransportDialer {
    let host: PhoneTestHost
    var endpoint: URL? { phoneTestURL }

    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        return Link(inner: PhoneTestTransport(host: host, dial: await host.accept(wire), wire: wire))
    }

    struct Link: Transport {
        let inner: PhoneTestTransport

        func send(_ frame: Data) async throws {
            if case .message(let message) = try FrameCodec.decodeFromClient(frame),
               case .command(let command)? = message.body, case .answerChiefItem? = command.body {
                _ = try await inner.host.answer(inner.dial, message)
                return
            }
            try await inner.send(frame)
        }

        func receive() async throws -> Data? { try await inner.receive() }
        func close() async { await inner.close() }
    }
}

@MainActor private struct A4468Scene {
    let model: PhoneModel
    let host: PhoneTestHost
    let filter: NeedsYouFilter
    let answers = NeedsYouAnswers()

    var rows: [NeedsYouChief] {
        let values = NeedsYouValues.of(hosts: model.hosts, facts: [:], answers: answers.state, now: Date(), model: model)
        return filter.apply(to: values).visible.chief
    }

    func state(_ next: NeedsYouNextChief) -> NeedsYouNextTest.State {
        next.state(visible: rows, filter: filter, answers: answers, model: model)
    }

    func send(note: String = "") throws -> NeedsYouNextChief {
        let visible = rows
        let question = try #require(visible.first)
        answers.answerChief(question, choiceID: note.isEmpty ? "usd" : "", note: note, model: model)
        return try #require(NeedsYouNextChief(after: question, visible: visible, filter: filter, answers: answers))
    }

    func publish(_ item: BNChiefItem) async throws {
        try await host.pushHostEvent(.with { $0.chiefItemUpserted = item })
        let seq = await host.hostSeq
        await phoneEventually("Updated Chief items") { model.hosts.first?.host.seq == seq }
    }

    func finish(refused: Bool = false) async throws {
        await phoneEventually("The answer reached Chief") {
            await host.commands.contains { if case .answerChiefItem = $0 { true } else { false } }
        }
        let commands = await host.messages.compactMap { message -> BNCommand? in
            guard case .command(let command)? = message.body, case .answerChiefItem? = command.body else { return nil }
            return command
        }
        let command = try #require(commands.first)
        var item = ChiefSamples.items()[0]
        item.answeredMs = ChiefSamples.nowMs
        item.choiceID = command.answerChiefItem.choiceID
        item.note = command.answerChiefItem.note
        try await publish(item)
        #expect(answers.confirmedChief(in: model) == nil)
        var result = BNHostMessage()
        result.commandResult.commandID = command.commandID
        if refused { result.commandResult.error.code = .failedPrecondition }
        else { result.commandResult.chiefItem = item }
        try await host.push(result)
        await phoneEventually("Chief replied") { answers.state.chiefSending.isEmpty }
        #expect(await host.commands.count(where: { if case .answerChiefItem = $0 { true } else { false } }) == 1)
    }
}

@MainActor private func a4468Scene(_ body: @MainActor (A4468Scene) async throws -> Void) async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    var snapshot = phoneSnapshot()
    snapshot.chiefItems = ChiefSamples.items()
    snapshot.chiefItems[1].title = "Café"
    await host.set(snapshot: snapshot)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in A4468Dialer(host: host) },
        hasTailnet: { true }, timing: phoneTestTiming)
    let scene = A4468Scene(model: model, host: host, filter: NeedsYouFilter(kind: .decide, recordID: record.id))
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Two current decisions") { scene.rows.count == 2 && scene.rows.first?.receiptSource != nil }
    scene.answers.testVisit(true)
    do { try await body(scene) }
    catch {
        await model.stop()
        throw error
    }
    await model.stop()
}

@MainActor @Test(arguments: ["", "Use the other currency"])
func a4468_confirmedChoiceOrNoteRevealsOnlyTheOriginalNextDecision(_ note: String) async throws {
    try await a4468Scene { scene in
        let old = scene.rows
        let next = try scene.send(note: note)
        #expect(next.key == old.last?.key && scene.state(next) == .waiting)
        #expect(next.state(visible: Array(old.reversed()), filter: scene.filter, answers: scene.answers, model: scene.model) == .cancel)
        try await scene.finish()
        #expect(scene.state(next) == .reveal)
        #expect(scene.answers.confirmedChief(in: scene.model) == next.submission)
        #expect(NeedsYouNextTest.titleOutside(CGRect(x: 0, y: -300, width: 240, height: 200)))
        #expect(!NeedsYouNextTest.titleOutside(CGRect(x: 0, y: -40, width: 240, height: 200)))
        #expect(next.state(visible: scene.rows, filter: .init(), answers: scene.answers, model: scene.model) == .cancel)
        var stale = scene.rows
        try #require(stale.count == 1)
        stale[0].receiptSource = nil
        #expect(next.state(visible: stale, filter: scene.filter, answers: scene.answers, model: scene.model) == .cancel)
        var replacement = try #require(scene.rows.first?.item)
        replacement.title = "Cafe\u{301}"
        try await scene.publish(replacement)
        #expect(scene.state(next) == .cancel)
    }
}

@MainActor @Test func a4468_refusedButGoneIsNotAConfirmation() async throws {
    try await a4468Scene { scene in
        let next = try scene.send()
        try await scene.finish(refused: true)
        #expect(scene.answers.state.chiefAnswered.count == 1 && scene.rows.first?.key == next.key)
        #expect(scene.state(next) == .cancel)
    }
}

@MainActor @Test func a4468_returningDoesNotResumeAPendingScroll() async throws {
    try await a4468Scene { scene in
        let next = try scene.send()
        scene.answers.testVisit(false)
        scene.answers.testVisit(true)
        try await scene.finish()
        #expect(scene.state(next) == .cancel)
    }
}
