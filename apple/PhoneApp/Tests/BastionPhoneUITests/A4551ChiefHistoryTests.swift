import SwiftUI
import Testing
#if os(macOS)
import AppKit
#endif
@testable import BastionKit
@testable import BastionPhoneUI

private actor ChiefHistoryReplies {
    enum Kind { case all, empty, cut, refused }
    private(set) var requests: [BNReadChiefAnswers] = []
    private var waiting: (BNCommand, PhoneTestWire)?

    func receive(_ command: BNCommand, request: BNReadChiefAnswers, on wire: PhoneTestWire) {
        requests.append(request)
        waiting = (command, wire)
    }

    func release(_ kind: Kind) async throws {
        guard let (command, wire) = waiting, let target = requests.last else { throw PhoneTestFailure("Missing Chief check") }
        waiting = nil
        var reply = BNHostMessage()
        reply.commandResult.commandID = command.commandID
        reply.commandResult.chiefAnswers.target = target
        switch kind {
        case .empty: break
        case .refused:
            reply.commandResult.error.code = .failedPrecondition
            reply.commandResult.error.message = "Private host details"
        case .cut:
            reply.commandResult.chiefAnswers.cut = true
            reply.commandResult.chiefAnswers.receipts = (0..<Limits.chiefAnswersMax).map { _ in
                .with { $0.itemID = BastionID.make(); $0.outcome = .works; $0.answeredMs = target.toMs - 1 }
            }
        case .all:
            let outcomes: [BNChiefReceiptOutcome] = [.questionAnswered, .looksRight, .somethingWrong, .works, .doesNotWork]
            reply.commandResult.chiefAnswers.receipts = outcomes.map { answer in
                .with {
                    $0.itemID = BastionID.make()
                    $0.outcome = answer
                    $0.answeredMs = answer == .doesNotWork ? target.fromMs : target.toMs - 1
                }
            }
        }
        await wire.push(try FrameCodec.encode(reply))
    }
}

private struct ChiefHistoryDialer: TransportDialer {
    let host: PhoneTestHost
    let replies: ChiefHistoryReplies
    var endpoint: URL? { phoneTestURL }

    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return Link(inner: PhoneTestTransport(host: host, dial: dial, wire: wire), replies: replies)
    }

    struct Link: Transport {
        let inner: PhoneTestTransport
        let replies: ChiefHistoryReplies

        func send(_ frame: Data) async throws {
            if case .message(let message) = try FrameCodec.decodeFromClient(frame),
               case .command(let command)? = message.body, case .readChiefAnswers(let request)? = command.body {
                await replies.receive(command, request: request, on: inner.wire)
            } else {
                try await inner.send(frame)
            }
        }

        func receive() async throws -> Data? { try await inner.receive() }
        func close() async { await inner.close() }
    }
}

@MainActor private struct ChiefHistoryScene {
    let model: PhoneModel
    let folder: PhoneTempFolder
    let host: PhoneTestHost
    let record: HostRecord
    let replies: ChiefHistoryReplies
    let answers = NeedsYouAnswers()

    static func start(name: String = "Home Mac") async throws -> Self {
        let host = PhoneTestHost()
        let folder = try PhoneTempFolder().make()
        let keys = MemoryDeviceKeys()
        let record = try await pairedRecord(name: name, host: host, keys: keys)
        try folder.records.save([record])
        let replies = ChiefHistoryReplies()
        let model = PhoneModel(records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
                               colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in ChiefHistoryDialer(host: host, replies: replies) },
                               hasTailnet: { true }, timing: phoneTestTiming)
        model.start()
        model.setActive(true, chatID: nil)
        await phoneEventually("Current Mac") { model.agentSource(on: record.id) != nil }
        let scene = Self(model: model, folder: folder, host: host, record: record, replies: replies)
        scene.answers.testVisit(true)
        return scene
    }

    func stop() async {
        await model.stop()
        folder.remove()
    }

    func request() throws -> NeedsYouChiefCheck {
        let visit = try #require(answers.listVisit)
        let mac = try #require(NeedsYouChiefCheck.machines(in: model).first)
        return try #require(NeedsYouChiefCheck(mac, visit: visit, now: Date(), calendar: .current))
    }

    func hasOnlyReads() async -> Bool {
        await host.commands.allSatisfy { if case .setPresence = $0 { true } else { false } }
    }
}

@MainActor @Test func a4551_onePairedReadUsesTheCapturedLocalDayAndNeutralOutcomes() async throws {
    let scene = try await ChiefHistoryScene.start()
    defer { Task { await scene.stop() } }
    let check = try scene.request()
    let task = Task {
        await check.read(in: scene.model, answers: scene.answers, calendar: { .current }, presented: { true })
    }
    await phoneEventually("One history check") { await scene.replies.requests.count == 1 }
    #expect(await scene.replies.requests == [check.window.request])
    try await scene.replies.release(.all)
    let result = await task.value
    let report = try #require(result).get()
    let outcomes = report.reply.receipts.map { NeedsYouChiefCheck.outcome($0.outcome) }
    #expect(outcomes == ["Question answered", "Looks right", "Something is wrong", "Works", "Does not work"])
    let first = try #require(report.reply.receipts.first)
    let last = try #require(report.reply.receipts.last)
    #expect(abs(report.answerDate(first).timeIntervalSince(check.window.checkedAt)) < 0.002)
    let start = Calendar.current.startOfDay(for: check.window.checkedAt)
    #expect(abs(report.answerDate(last).timeIntervalSince(start)) < 0.002)
    #expect(check.current(in: scene.model, answers: scene.answers, now: Date(), calendar: .current) != nil)
    let tomorrow = try #require(Calendar.current.date(byAdding: .day, value: 1, to: check.window.checkedAt))
    #expect(check.current(in: scene.model, answers: scene.answers, now: tomorrow, calendar: .current) == nil)
    var changed = Calendar.current
    changed.timeZone = try #require(TimeZone(identifier: changed.timeZone.identifier == "Asia/Tokyo" ? "Asia/Seoul" : "Asia/Tokyo"))
    #expect(check.current(in: scene.model, answers: scene.answers, now: Date(), calendar: changed) == nil)
    #expect(await scene.hasOnlyReads())
    #expect(await scene.replies.requests.count == 1)
}

@MainActor @Test func a4551_cancellationAndChangedVisitOrClockDropTheReport() async throws {
    let scene = try await ChiefHistoryScene.start()
    defer { Task { await scene.stop() } }
    let hidden = try scene.request()
    let missing = await hidden.read(in: scene.model, answers: scene.answers, calendar: { .current }, presented: { false })
    #expect(missing == nil)
    #expect(await scene.replies.requests.isEmpty)
    enum Change: CaseIterable { case cancel, visit, generation }
    for (index, change) in Change.allCases.enumerated() {
        let check = try scene.request()
        let task = Task {
            await check.read(in: scene.model, answers: scene.answers, calendar: { .current }, presented: { true })
        }
        await phoneEventually("Explicit history request") { await scene.replies.requests.count == index + 1 }
        switch change {
        case .cancel: task.cancel()
        case .visit:
            scene.answers.testVisit(false)
            scene.answers.testVisit(true)
        case .generation: scene.model.modelListsConnection[scene.record.id, default: 0] += 1
        }
        try await scene.replies.release(.all)
        #expect(await task.value == nil)
    }
    #expect(NeedsYouChiefCheck.machines(in: scene.model).isEmpty)
    #expect(await scene.hasOnlyReads())
}

@MainActor @Test func a4551_unsafeMachineLabelsAreNeverOffered() async throws {
    let scene = try await ChiefHistoryScene.start(name: BastionID.make())
    defer { Task { await scene.stop() } }
    #expect(NeedsYouChiefCheck.machines(in: scene.model).isEmpty)
    #expect(await scene.replies.requests.isEmpty)
}

#if os(macOS)
@MainActor @Test func a4551_compactDisclosureWaitsForATapAndRefreshesOnlyOnRequest() async throws {
    let scene = try await ChiefHistoryScene.start()
    defer { Task { await scene.stop() } }
    let page = NeedsYouDoneToday(model: scene.model, filter: .init(), answers: scene.answers, presented: { true })
    let (window, view) = PhoneSnapshot.laidOutView(of: page.frame(width: 284), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    @MainActor func node(_ suffix: String) -> A3012Node? {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).first { $0.id == "needsYou.history" + suffix }
    }
    #expect(node(".check") == nil)
    #expect(node("")?.press() == true)
    await phoneEventually("Machine shown") { node(".check") != nil }
    #expect(await scene.replies.requests.isEmpty)
    #expect(node(".check")?.press() == true)
    await phoneEventually("Paired check") { await scene.replies.requests.count == 1 && node(".waiting") != nil }
    try await scene.replies.release(.empty)
    await phoneEventually("Empty report") { node(".empty") != nil && node(".source") != nil }
    #expect(node(".row") == nil)
    #expect(await scene.replies.requests.count == 1)
    #expect(node(".check")?.press() == true)
    await phoneEventually("Explicit refresh") { await scene.replies.requests.count == 2 }
    try await scene.replies.release(.cut)
    await phoneEventually("Newest rows only") { node(".cut") != nil && node(".row") != nil }
    #expect(node(".empty") == nil)
    #expect(node(".check")?.press() == true)
    await phoneEventually("One more tap") { await scene.replies.requests.count == 3 }
    try await scene.replies.release(.refused)
    await phoneEventually("Safe error") { node(".unavailable") != nil }
    #expect(node(".source") == nil && node(".row") == nil)
    let messages = a3012Nodes(view).map { node -> String in
        let label = node.object.accessibilityLabel?() ?? ""
        let value: (() -> Any?)? = node.object.accessibilityValue
        return label + (value?() as? String ?? "")
    }.joined()
    #expect(!messages.contains("Private host details") && !messages.contains(scene.record.id) && !messages.contains(phoneTestHostID))
    #expect(node("")?.press() == true)
    await phoneEventually("Closed") { node(".check") == nil && node(".unavailable") == nil }
    #expect(await scene.replies.requests.count == 3)
    #expect(await scene.hasOnlyReads())
}

@MainActor @Test func a4551_filteredListsOmitTheAllMachinesDisclosure() async throws {
    let scene = try await ChiefHistoryScene.start()
    defer { Task { await scene.stop() } }
    for filter in [NeedsYouFilter(kind: .test), .init(recordID: scene.record.id),
                   .init(projectID: .init(recordID: scene.record.id, projectID: BastionID.make()))] {
        let page = NeedsYouDoneToday(model: scene.model, filter: filter, answers: scene.answers, presented: { true })
        let list = VStack {
            Text("Needs you").accessibilityIdentifier("a4551.list")
            page
        }
        let (window, view) = PhoneSnapshot.laidOutView(of: list.frame(width: 284), dynamicTypeSize: .large)
        defer { window.orderOut(nil) }
        let nodes = a3012Nodes(view)
        #expect(nodes.contains { $0.id == "a4551.list" })
        #expect(!nodes.contains { $0.id == "needsYou.history" })
    }
    #expect(await scene.replies.requests.isEmpty)
}
#endif
