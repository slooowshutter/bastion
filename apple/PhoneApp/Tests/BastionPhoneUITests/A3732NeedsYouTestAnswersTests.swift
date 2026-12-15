import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

/// Leave answers in flight while progress events, a pairing or the host stream change.
private actor ReviewReplies32 {
    enum Reply { case done, declined, unexpected }
    var received: [BNAnswerCurrentTest] = []
    private var replies: [(String, PhoneTestWire)] = []

    func hold(_ command: BNCommand, wire: PhoneTestWire) -> Bool {
        switch command.body {
        case .answerTestItem?:
            Issue.record("An iPhone answer bypassed the checked command")
            return false
        case .answerCurrentTest(let request)?:
            received.append(request)
            replies.append((command.commandID, wire))
            return true
        default: return false
        }
    }

    func answer(_ index: Int, _ reply: Reply) async throws {
        guard replies.indices.contains(index) else { throw PhoneTestFailure("missing checked command") }
        let (id, wire) = replies[index]
        var message = BNHostMessage()
        message.commandResult.commandID = id
        switch reply {
        case .done: message.commandResult.done = BNDone()
        case .declined:
            message.commandResult.error.code = .failedPrecondition
            message.commandResult.error.message = "private-host-message"
        case .unexpected: message.commandResult.machineHealth = MachineHealthSample.health(.healthy)
        }
        await wire.push(try FrameCodec.encode(message))
    }
}

private struct ReviewDialer32: TransportDialer {
    let host: PhoneTestHost
    let replies: ReviewReplies32
    var endpoint: URL? { phoneTestURL }

    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return Link(inner: PhoneTestTransport(host: host, dial: dial, wire: wire), replies: replies)
    }

    struct Link: Transport {
        let inner: PhoneTestTransport
        let replies: ReviewReplies32
        func send(_ frame: Data) async throws {
            if case .message(let request) = try FrameCodec.decodeFromClient(frame),
               case .command(let command)? = request.body, await replies.hold(command, wire: inner.wire) { return }
            try await inner.send(frame)
        }
        func receive() async throws -> Data? { try await inner.receive() }
        func close() async { await inner.close() }
    }
}

@MainActor private struct Review32 {
    let folder: PhoneTempFolder
    let host: PhoneTestHost
    let record: HostRecord
    let model: PhoneModel
    let replies: ReviewReplies32
    let space: BNWorkspace
    let initial: BNWorkspaceProgress
    let answers = NeedsYouAnswers()

    static func start() async throws -> Self {
        let folder = try PhoneTempFolder().make()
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
        let space = snapshot.workspaces[0]
        var progress = BNWorkspaceProgress()
        progress.workspaceID = space.workspaceID
        progress.updatedMs = 3
        progress.tests = [.with {
            $0.id = "menu"
            $0.title = "Test Café"
            $0.url = "/menu"
            $0.steps = ["Ouvrir", "", "Fermer"]
            $0.expect = "Fermé"
            $0.answer = .open
        }]
        snapshot.workspaceProgress = [progress]
        await host.set(snapshot: snapshot)
        let replies = ReviewReplies32()
        let model = PhoneModel(
            records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
            colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in ReviewDialer32(host: host, replies: replies) },
            hasTailnet: { true }, timing: phoneTestTiming)
        model.start()
        let fixture = Self(folder: folder, host: host, record: record, model: model, replies: replies, space: space, initial: progress)
        await fixture.ready(1)
        return fixture
    }

    func stop() async {
        await model.stop()
        folder.remove()
    }

    var tests: [NeedsYouTest] {
        NeedsYouValues.of(hosts: model.hosts, facts: [:], answers: answers.state, now: Date(), model: model).tests
    }

    func ready(_ revision: Int) async {
        await phoneEventually("fresh Mac \(revision)") {
            model.modelListsConnection[record.id] == revision && model.hosts.first?.state == .ready
                && model.hosts.first?.catchingUp == false
        }
    }

    func post(_ event: BNHostEvent) async throws {
        try await host.pushHostEvent(event)
        let seq = await host.hostSeq
        await phoneEventually("review event applied") { model.hosts.first?.host.seq == seq }
    }

    func send(_ choice: BNTestAnswer, _ test: NeedsYouTest, note: String = "") {
        answers.send(choice, note: note, for: test, model: model)
    }

    func request(_ index: Int) async throws -> BNAnswerCurrentTest {
        await phoneEventually("checked answer \(index)") { await replies.received.count > index }
        let received = await replies.received
        try #require(received.count == index + 1)
        return received[index]
    }
}

@MainActor @Test func a3732_oneCheckPerOpenItemCarriesTheRawStepsAndExactPlacement() async throws {
    let fixture = try await Review32.start()
    defer { Task { await fixture.stop() } }
    var progress = fixture.initial
    for (index, choice) in [BNTestAnswer.works, .later, .doesNotWork].enumerated() {
        let test = try #require(fixture.tests.first)
        try #require(test.target != nil)
        #expect(test.steps == ["Ouvrir", "Fermer"])
        let note = choice == .doesNotWork ? "Toujours fermé 🧭" : ""
        fixture.send(choice, test, note: note)
        fixture.send(.works, test)
        let request = try await fixture.request(index)
        #expect(fixture.tests.first?.sending == choice)
        #expect(request.answer.answer == choice)
        #expect(request.answer.note == note)
        #expect(request.answer.itemID == test.itemID)
        #expect(request.answer.workspaceID == fixture.space.workspaceID)
        #expect(request.projectID == fixture.space.projectID)
        #expect(request.branch == fixture.space.branch)
        #expect(request.workspaceCreatedMs == fixture.space.createdMs)
        #expect(request.progressUpdatedMs == progress.updatedMs)
        #expect(request.expectedItem == progress.tests[0])
        try await fixture.replies.answer(index, .done)
        await phoneEventually("hidden after receipt") { fixture.tests.isEmpty }
        fixture.send(.later, test)
        progress.updatedMs += 1
        try await fixture.post(.with { $0.workspaceProgressUpserted = progress })
        #expect(fixture.tests.first?.target != nil)
        #expect(fixture.tests.first?.sending == nil && fixture.tests.first?.failure == nil)
    }
    #expect(await fixture.replies.received.count == 3)
}

@MainActor @Test func a3732_staleEditorCannotFollowTheItemAcrossProgressBranchProjectOrEpoch() async throws {
    let fixture = try await Review32.start()
    defer { Task { await fixture.stop() } }
    let test = try #require(fixture.tests.first)
    try #require(test.target != nil)
    func declineOldNote() {
        fixture.send(.doesNotWork, test, note: "private-old-note")
        #expect(fixture.tests.first?.sending == nil)
    }

    // These edits keep the same record, workspace, item ID and progress time.
    // The title even compares equal as a Swift String.
    let edits: [(inout BNTestItem) -> Void] = [
        { $0.title = "Test Cafe\u{301}" }, { $0.url = "/elsewhere" }, { $0.expect = "Ouvert" },
        { $0.steps.reverse() }, { $0.steps = ["Ouvrir", "Fermer"] }
    ]
    for edit in edits {
        var changed = fixture.initial
        edit(&changed.tests[0])
        try await fixture.post(.with { $0.workspaceProgressUpserted = changed })
        #expect(fixture.tests.first?.target != test.target)
        declineOldNote()
    }
    var changed = fixture.initial
    changed.updatedMs += 1
    try await fixture.post(.with { $0.workspaceProgressUpserted = changed })
    declineOldNote()
    try await fixture.post(.with { $0.workspaceProgressUpserted = fixture.initial })
    let workEdits: [(inout BNWorkspace) -> Void] = [
        { $0.branch += "-other" }, { $0.createdMs += 1 }, { $0.projectID = BastionID.make() }
    ]
    for edit in workEdits {
        var workspace = fixture.space
        edit(&workspace)
        try await fixture.post(.with { $0.workspaceUpserted = workspace })
        declineOldNote()
    }
    try await fixture.post(.with { $0.workspaceUpserted = fixture.space })
    let stream = await fixture.host.subscriber(of: "host")
    let subscriber = try #require(stream)
    var reset = BNHostMessage()
    reset.resumeReset.handle = subscriber.handle
    reset.resumeReset.epoch = 2
    reset.resumeReset.reason = .snapshotOnly
    reset.resumeReset.host.seq = await fixture.host.hostSeq
    reset.resumeReset.host.snapshot = await fixture.host.snapshot
    try await fixture.host.push(reset)
    await phoneEventually("fresh host epoch") { fixture.model.hosts.first?.host.epoch == 2 }
    declineOldNote()

    let fresh = try #require(fixture.tests.first)
    fixture.send(.works, fresh)
    let request = try await fixture.request(0)
    #expect(request.answer.answer == .works)
    #expect(request.answer.note.isEmpty)
    try await fixture.replies.answer(0, .done)
    await phoneEventually("only the current answer was taken") { fixture.tests.isEmpty }
    #expect(await fixture.replies.received.count == 1)
}

@MainActor @Test func a3732_incompleteAndAmbiguousQuestionsHaveNoSubmitTarget() async throws {
    let fixture = try await Review32.start()
    defer { Task { await fixture.stop() } }
    let original = try #require(fixture.tests.first)
    let invalid: [(inout BNWorkspaceProgress) -> Void] = [
        { $0.updatedMs = 0 }, { $0.tests[0].answer = .unspecified },
        { $0.tests[0].answeredMs = 1 }, { $0.tests[0].laterUntilMs = 1 },
        { $0.tests[0].note = "not open" }, { $0.tests += $0.tests }
    ]
    for edit in invalid {
        var next = fixture.initial
        edit(&next)
        try await fixture.post(.with { $0.workspaceProgressUpserted = next })
        #expect(fixture.tests.allSatisfy { $0.target == nil })
        fixture.send(.later, original)
    }
    try await fixture.post(.with { $0.workspaceProgressUpserted = fixture.initial })
    var duplicate = fixture.record
    duplicate.id = BastionID.make()
    fixture.model.add(duplicate)
    #expect(fixture.tests.allSatisfy { $0.target == nil })
    fixture.send(.works, original)
    #expect(await fixture.replies.received.isEmpty)
}

@MainActor @Test func a3732_sameQuestionCanRetrySafeFailuresAndAnOlderReceiptCannotHideNewProgress() async throws {
    let fixture = try await Review32.start()
    defer { Task { await fixture.stop() } }
    for (index, reply) in [ReviewReplies32.Reply.declined, .unexpected].enumerated() {
        let test = try #require(fixture.tests.first)
        fixture.send(.doesNotWork, test, note: "private-owner-note")
        _ = try await fixture.request(index)
        #expect(fixture.tests.first?.failure == nil)
        try await fixture.replies.answer(index, reply)
        await phoneEventually("same question can be answered again") {
            fixture.tests.first?.failure != nil && fixture.tests.first?.sending == nil
        }
        let failure = try #require(fixture.tests.first?.failure)
        #expect(!failure.isEmpty)
        #expect(!failure.contains("private") && !failure.contains("Café"))
    }

    var changed = fixture.initial
    for (offset, reply) in [ReviewReplies32.Reply.done, .declined].enumerated() {
        let old = try #require(fixture.tests.first)
        fixture.send(.works, old)
        let index = offset + 2
        _ = try await fixture.request(index)
        changed.tests[0].title += "!"
        try await fixture.post(.with { $0.workspaceProgressUpserted = changed })
        let fresh = try #require(fixture.tests.first)
        #expect(fresh.target != old.target)
        #expect(fresh.sending == nil && fresh.failure == nil)
        try await fixture.replies.answer(index, reply)
    }
    let latest = try #require(fixture.tests.first)
    fixture.send(.later, latest)
    let request = try await fixture.request(4)
    #expect(request.expectedItem == changed.tests[0])
    #expect(fixture.tests.first?.sending == .later && fixture.tests.first?.failure == nil)
    try await fixture.replies.answer(4, .done)
    await phoneEventually("fresh receipt applied") { fixture.tests.isEmpty }
}

@MainActor @Test func a3732_interruptedAnswerIsNeitherReplayedNorRetargetedOnReconnectAndReplacement() async throws {
    let fixture = try await Review32.start()
    defer { Task { await fixture.stop() } }
    let first = try #require(fixture.tests.first)
    fixture.send(.doesNotWork, first, note: "private-old-note")
    _ = try await fixture.request(0)
    await fixture.host.dropAll()
    await fixture.ready(2)
    let resumed = try #require(fixture.tests.first)
    await phoneEventually("lost receipt reported separately from the fresh question") {
        fixture.answers.interruption?.contains("unconfirmed") == true
    }
    #expect(resumed.sending == nil && resumed.failure == nil && resumed.target != first.target)
    fixture.send(.works, first)
    fixture.send(.later, resumed)
    let second = try await fixture.request(1)
    #expect(second.answer.answer == .later)
    fixture.model.add(fixture.record)
    await fixture.ready(3)
    let replacement = try #require(fixture.tests.first)
    #expect(replacement.sending == nil && replacement.failure == nil && replacement.target != resumed.target)
    fixture.send(.doesNotWork, resumed, note: "private-old-note")
    fixture.send(.works, replacement)
    let third = try await fixture.request(2)
    #expect(third.answer.answer == .works && third.answer.note.isEmpty)
    try await fixture.replies.answer(2, .done)
    await phoneEventually("only current host confirmed") { fixture.tests.isEmpty }
    let received = await fixture.replies.received
    #expect(received.map(\.answer.answer) == [.doesNotWork, .later, .works])
}
