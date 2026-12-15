import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

/// Delay only checked answers, so the real host stream can change first.
private actor ReceiptHost {
    private var held: [(String, PhoneTestWire)] = []
    private(set) var submitted: [String] = []

    func capture(_ command: BNCommand, on wire: PhoneTestWire) -> Bool {
        guard case .answerCurrentTest(let request)? = command.body else {
            if case .answerTestItem? = command.body { Issue.record("Unchecked answer") }
            return false
        }
        submitted.append(request.answer.itemID)
        held.append((command.commandID, wire))
        return true
    }

    func reply(_ index: Int, accepted: Bool = true) async throws {
        guard held.indices.contains(index) else { throw PhoneTestFailure("Expected a checked test answer") }
        var message = BNHostMessage()
        let (id, wire) = held[index]
        message.commandResult.commandID = id
        if accepted { message.commandResult.done = BNDone() }
        else { message.commandResult.error.code = .failedPrecondition }
        await wire.push(try FrameCodec.encode(message))
    }
}

private struct ReceiptDialer: TransportDialer {
    let host: PhoneTestHost
    let replies: ReceiptHost
    var endpoint: URL? { phoneTestURL }

    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return Link(inner: PhoneTestTransport(host: host, dial: dial, wire: wire), replies: replies)
    }

    struct Link: Transport {
        let inner: PhoneTestTransport
        let replies: ReceiptHost

        func send(_ frame: Data) async throws {
            if case .message(let request) = try FrameCodec.decodeFromClient(frame),
               case .command(let command)? = request.body, await replies.capture(command, on: inner.wire) { return }
            try await inner.send(frame)
        }
        func receive() async throws -> Data? { try await inner.receive() }
        func close() async { await inner.close() }
    }
}

@MainActor private struct ReceiptScene {
    let host: PhoneTestHost
    let model: PhoneModel
    let replies: ReceiptHost
    let initial: BNHostSnapshot
    let answers = NeedsYouAnswers()

    var receipt: UUID? { answers.confirmedTest(in: model) }

    func send(_ id: String, _ choice: BNTestAnswer = .works) async throws {
        let tests = NeedsYouValues.of(hosts: model.hosts, facts: [:], answers: answers.state, now: Date(), model: model).tests
        let test = try #require(tests.first { $0.itemID == id })
        let before = await replies.submitted.count
        answers.send(choice, note: choice == .doesNotWork ? "Missing labels" : "", for: test, model: model)
        await phoneEventually("checked test answer") { await replies.submitted.count > before }
        #expect(receipt == nil)
    }

    func post(_ event: BNHostEvent) async throws {
        try await host.pushHostEvent(event)
        let seq = await host.hostSeq
        await phoneEventually("updated workspace") { model.hosts.first?.host.seq == seq }
    }

    func finish(_ index: Int, accepted: Bool = true) async throws {
        try await replies.reply(index, accepted: accepted)
        await phoneEventually("checked answer received") { answers.state.sending.isEmpty }
    }
}

@MainActor private func withReceiptScene(_ body: @MainActor (ReceiptScene) async throws -> Void) async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    var snapshot = phoneSnapshot(workspace: BastionID.make())
    snapshot.projects[0].projectID = BastionID.make()
    snapshot.projects[0].kind = .git
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].projectID = snapshot.projects[0].projectID
    snapshot.workspaces[0].createdMs = 2
    var progress = BNWorkspaceProgress()
    progress.workspaceID = snapshot.workspaces[0].workspaceID
    progress.updatedMs = 3
    progress.tests = ["charts", "menu"].map { name in
        .with { $0.id = name; $0.title = name; $0.answer = .open }
    }
    snapshot.workspaceProgress = [progress]
    await host.set(snapshot: snapshot)
    let replies = ReceiptHost()
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in ReceiptDialer(host: host, replies: replies) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    await phoneEventually("ready host") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    let scene = ReceiptScene(host: host, model: model, replies: replies, initial: snapshot)
    scene.answers.testVisit(true)
    do {
        try await body(scene)
    } catch {
        await model.stop()
        throw error
    }
    await model.stop()
}

@MainActor @Test func a4034_aDisappearingTestIsNotConfirmedUntilItsCommandSucceeds() async throws {
    try await withReceiptScene { scene in
        try await scene.send("charts", .doesNotWork)
        var changed = scene.initial.workspaceProgress[0]
        changed.tests.removeFirst()
        changed.updatedMs += 1
        try await scene.post(.with { $0.workspaceProgressUpserted = changed })
        #expect(scene.receipt == nil)
        try await scene.finish(0)
        let id = try #require(scene.receipt)
        scene.answers.dismissTestReceipt(id)
        #expect(scene.receipt == nil)
        try await scene.send("menu", .later)
        try await scene.finish(1)
        let second = try #require(scene.receipt)
        scene.answers.dismissTestReceipt(id)
        #expect(second != id && scene.receipt == second)
        scene.answers.testVisit(false)
        scene.answers.testVisit(true)
        #expect(scene.receipt == nil)
        #expect(await scene.replies.submitted == ["charts", "menu"])
    }
}

@MainActor @Test func a4034_onlyTheLatestSubmissionCanShowEvenIfItWasRefused() async throws {
    try await withReceiptScene { scene in
        try await scene.send("charts")
        try await scene.send("menu")
        try await scene.replies.reply(1, accepted: false)
        await phoneEventually("visible rejection") { !scene.answers.state.failed.isEmpty }
        #expect(scene.receipt == nil)
        try await scene.finish(0)
        #expect(scene.receipt == nil)
        try await scene.send("menu")
        scene.answers.testVisit(false)
        scene.answers.testVisit(true)
        try await scene.finish(2)
        #expect(scene.receipt == nil)
        #expect(scene.answers.state.answered.count == 2)
        #expect(await scene.replies.submitted == ["charts", "menu", "menu"])
    }
}

@MainActor @Test func a4034_aReplacementWithTheSameIDsCannotInheritAnAcknowledgement() async throws {
    try await withReceiptScene { scene in
        try await scene.send("charts")
        var changed = scene.initial.workspaceProgress[0]
        changed.tests[0].title += " updated"
        try await scene.post(.with { $0.workspaceProgressUpserted = changed })
        try await scene.finish(0)
        #expect(scene.receipt == nil)
        try await scene.send("menu")
        var workspace = scene.initial.workspaces[0]
        workspace.branch += "-other"
        try await scene.post(.with { $0.workspaceUpserted = workspace })
        try await scene.finish(1)
        #expect(scene.receipt == nil)
        #expect(scene.answers.state.answered.count == 2)
    }
}

@MainActor @Test func a4034_disconnectRetiresAConfirmedAnswerAndDoesNotReplay() async throws {
    try await withReceiptScene { scene in
        try await scene.send("charts")
        try await scene.finish(0)
        try #require(scene.receipt != nil)
        await scene.host.dropAll()
        await phoneEventually("reconnected host") {
            scene.model.hosts.first?.state == .ready && scene.model.modelListsConnection.values.contains(2)
        }
        #expect(scene.receipt == nil)
        #expect(await scene.replies.submitted == ["charts"])
    }
}
