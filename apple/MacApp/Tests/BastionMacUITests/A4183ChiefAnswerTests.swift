import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a4183Controls(_ bench: A3003Bench, _ itemID: String) throws -> NeedsYouChiefAnswers {
    let chief = try bench.chief(itemID)
    let drawn = try #require(bench.model.needsYou.shown[chief.id])
    return NeedsYouChiefAnswers(model: bench.model, work: bench.work, chief: chief, token: drawn.token)
}

@MainActor @Test func a4183_retainedChoicesAndSendCannotUseAnotherDrawingsNoteOrDelay() async throws {
    let box = A959States()
    let host = try await A929Host()
    defer { Task { await host.stop() } }
    await a3003Engine(host)
    let bench = try A3003Bench(box, connection: host.connection)
    let question = ChiefSamples.questionItemID
    let key = bench.key(question)
    try await bench.front(question, box)
    let first = try a4183Controls(bench, question)
    let oldChoice = first.action(for: "eur")
    let oldSend = first.action(for: "")
    bench.model.pickNeedsYou(bench.key(ChiefSamples.resultItemID))
    oldChoice()
    #expect(bench.work.sending.isEmpty)
    try await bench.front(ChiefSamples.resultItemID, box)
    try await bench.front(question, box)
    let current = try a4183Controls(bench, question)
    #expect(current.token != first.token && current.chief.card == first.chief.card)
    bench.work.notes[key] = "Show both amounts."
    oldChoice()
    oldSend()
    #expect(bench.work.sending.isEmpty && bench.work.notes[key] == "Show both amounts.")
    #expect(bench.model.needsYouArmed(key))
    #expect(await a3003Answers(host).isEmpty)
    let send = current.action(for: "")
    send()
    send()
    try await a35Until("the current question was answered once") {
        await a3003Answers(host) == ["\(question)  Show both amounts."]
    }
    #expect(await a3003Answers(host).count == 1)
}

@MainActor @Test func a4183_chiefResultCannotActBehindArtifactsOrAfterLeavingNeedsYou() async throws {
    let box = A959States()
    let host = try await A929Host()
    defer { Task { await host.stop() } }
    await a3003Engine(host)
    let bench = try A3003Bench(box, connection: host.connection)
    let model = bench.model
    let result = ChiefSamples.resultItemID
    try await bench.front(result, box)
    let old = try a4183Controls(bench, result)
    let accept = old.action(for: NeedsYouChiefWords.right)
    model.artifacts = DashboardArtifacts(model)
    accept()
    #expect(bench.work.sending.isEmpty && model.needsYou.refusal == nil)
    model.page = .overview
    accept()
    try await bench.until("the Chief card retired") { model.needsYou.shown[old.chief.id] == nil }
    model.page = .needsYou
    try await bench.front(result, box)
    let current = try a4183Controls(bench, result)
    #expect(current.token != old.token)
    accept()
    #expect(bench.work.sending.isEmpty)
    #expect(await a3003Answers(host).isEmpty)
    let fresh = current.action(for: NeedsYouChiefWords.right)
    fresh()
    try await a35Until("only the current result was accepted") {
        await a3003Answers(host) == ["\(result) right"]
    }
}
