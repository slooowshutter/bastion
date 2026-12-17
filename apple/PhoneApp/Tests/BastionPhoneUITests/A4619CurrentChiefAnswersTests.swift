import SwiftUI
import Testing
#if os(macOS)
import AppKit
#endif
@testable import BastionKit
@testable import BastionPhoneUI

/// Deliver the host update and reply separately. Watch both commands so a fallback cannot go unnoticed.
private actor AnswerLog {
    private(set) var commands: [BNCommand] = []
    func hold(_ command: BNCommand) -> Bool {
        switch command.body {
        case .answerCurrentChiefItem?, .answerChiefItem?:
            commands.append(command)
            return true
        default: return false
        }
    }
}

private struct AnswerDialer: TransportDialer {
    let host: PhoneTestHost
    let log: AnswerLog
    var endpoint: URL? { phoneTestURL }

    func dial() async throws -> any Transport {
        Link(inner: try await PhoneTestDialer(host: host).dial(), log: log)
    }

    struct Link: Transport {
        let inner: any Transport
        let log: AnswerLog

        func send(_ frame: Data) async throws {
            if case .message(let message) = try FrameCodec.decodeFromClient(frame),
               case .command(let command)? = message.body, await log.hold(command) { return }
            try await inner.send(frame)
        }

        func receive() async throws -> Data? { try await inner.receive() }
        func close() async { await inner.close() }
    }
}

@MainActor private final class QuestionScene {
    let model: PhoneModel
    let host: PhoneTestHost
    let log: AnswerLog
    let answers = NeedsYouAnswers()
    var visible = true
    var expanded = true
    var visit = UUID()
    var report: String?

    init(model: PhoneModel, host: PhoneTestHost, log: AnswerLog) {
        self.model = model
        self.host = host
        self.log = log
    }

    var list: NeedsYouValues {
        .of(hosts: model.hosts, facts: [:], answers: answers.state, now: Date(), model: model)
    }

    var home: PhoneHomeTestVisit {
        PhoneHomeTestVisit(id: visit, model: model, answers: answers,
                           visible: { [visit] in self.visible && self.visit == visit },
                           report: { self.report = $0 })
    }

    func publish(_ item: BNChiefItem) async throws {
        try await host.pushHostEvent(.with { $0.chiefItemUpserted = item })
        let seq = await host.hostSeq
        await phoneEventually("Chief update") { self.model.hosts.first?.host.seq == seq }
    }

    func first() async throws -> BNCommand {
        await phoneEventually("One request") { await self.log.commands.count >= 1 }
        let commands = await log.commands
        #expect(commands.count == 1)
        return try #require(commands.first)
    }

    func reply(_ command: BNCommand, item: BNChiefItem) async throws {
        var reply = BNHostMessage()
        reply.commandResult.commandID = command.commandID
        reply.commandResult.chiefItem = item
        try await host.push(reply)
        await phoneEventually("Chief reply") { self.answers.state.chiefSending.isEmpty }
    }
}

@MainActor private func withQuestion(checked: Bool = true, _ body: @MainActor (QuestionScene) async throws -> Void) async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    let workspace = BastionID.make()
    var snapshot = phoneSnapshot(workspace: workspace)
    snapshot.workspaces[0].createdMs = 1
    snapshot.supportsCheckedChiefAnswers = checked
    snapshot.chiefItems = [.with {
        $0.itemID = BastionID.make()
        $0.threadID = BastionID.make()
        $0.workspaceID = workspace
        $0.kind = .question
        $0.title = "Choose the name"
        $0.body = "What should appear on the chart?"
        $0.createdMs = 2
        $0.choices = [.with { $0.choiceID = "1"; $0.label = "Café" }, .with { $0.choiceID = "2"; $0.label = "Tea" }]
    }]
    await host.set(snapshot: snapshot)
    let log = AnswerLog()
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in AnswerDialer(host: host, log: log) },
        hasTailnet: { true }, timing: phoneTestTiming)
    let scene = QuestionScene(model: model, host: host, log: log)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Live Chief question") { scene.list.chief.first?.receiptSource != nil }
    do { try await body(scene) }
    catch {
        await model.stop()
        throw error
    }
    await model.stop()
}

@MainActor @Test func a4619_onlyTheReviewedChoiceAndOnlyOnItsOriginalHomeVisit() async throws {
    try await withQuestion { scene in
        let question = try #require(scene.list.chief.first)
        let home = scene.home
        home.choose("1", for: question) { true }
        home.choose("2", for: question) { true }
        let command = try await scene.first()
        guard case .answerCurrentChiefItem(let request)? = command.body else { Issue.record("Unchecked answer"); return }
        #expect(CheckedChiefAnswer.matches(request.expectedItem, question.item))
        #expect(request.answer.choiceID == "1" && request.answer.note.isEmpty)
        var answered = question.item
        answered.answeredMs = 3
        answered.choiceID = "1"
        try await scene.publish(answered)
        #expect(scene.answers.confirmedChief(in: scene.model, homeVisit: home.id) == nil)
        #expect(scene.list.chief.first?.sending == "1")
        try await scene.reply(command, item: answered)
        #expect(scene.list.chief.isEmpty)
        #expect(scene.answers.confirmedChief(in: scene.model, homeVisit: home.id) != nil)
        #expect(scene.answers.confirmedChief(in: scene.model) == nil)
        scene.visit = UUID()
        #expect(scene.answers.confirmedChief(in: scene.model, homeVisit: scene.visit) == nil)
        #expect(await scene.log.commands.count == 1)
    }
}

@MainActor @Test func a4619_noSubmissionAfterCollapseReplacementOrReconnection() async throws {
    try await withQuestion { scene in
        let first = try #require(scene.list.chief.first)
        let home = scene.home
        home.choose("1", for: first) { scene.expanded }
        scene.expanded = false
        await phoneEventually("Collapsed before enqueue") { scene.answers.state.chiefSending.isEmpty }
        home.choose("1", for: first) { true }
        scene.visible = false
        await phoneEventually("Covered before enqueue") { scene.answers.state.chiefSending.isEmpty }
        scene.visible = true
        scene.visit = UUID()
        home.choose("1", for: first) { true }
        var replacement = first.item
        replacement.choices[0].label = "Cafe\u{301}"
        try await scene.publish(replacement)
        scene.home.choose("1", for: first) { true }
        let second = try #require(scene.list.chief.first)
        scene.home.choose("unknown", for: second) { true }
        #expect(scene.answers.state.chiefSending.isEmpty)
        await scene.host.dropAll()
        await phoneEventually("Original connection retired") {
            guard let source = scene.list.chief.first?.receiptSource else { return false }
            return source != first.receiptSource
        }
        scene.home.choose("1", for: second) { true }
        #expect(scene.answers.state.chiefSending.isEmpty)
        #expect(await scene.log.commands.isEmpty)
    }
}

@MainActor @Test func a4619_listNoteWrongEchoNeverFallsBackOrConfirms() async throws {
    try await withQuestion { scene in
        scene.answers.testVisit(true)
        let question = try #require(scene.list.chief.first)
        scene.answers.answerChief(question, choiceID: "", note: "  Café  ", model: scene.model) { true }
        let command = try await scene.first()
        guard case .answerCurrentChiefItem(let request)? = command.body else { Issue.record("Unchecked answer"); return }
        #expect(request.answer.note == "Café" && request.answer.choiceID.isEmpty)
        var reply = question.item
        reply.answeredMs = 4
        reply.note = "Cafe\u{301}"
        try await scene.reply(command, item: reply)
        #expect(scene.answers.confirmedChief(in: scene.model) == nil)
        #expect(scene.answers.interruption?.contains("unconfirmed") == true)
        #expect(scene.list.chief.count == 1)
        #expect(await scene.log.commands.count == 1)
    }
}

@MainActor @Test func a4619_legacyAnswerOnlyFromNeedsYou() async throws {
    try await withQuestion(checked: false) { scene in
        let question = try #require(scene.list.chief.first)
        scene.home.choose("1", for: question) { true }
        #expect(scene.answers.state.chiefSending.isEmpty)
        #expect(PhoneHomeNeeds(scene.list, machines: []).items.first?.chief == nil)
        scene.answers.testVisit(true)
        scene.answers.answerChief(question, choiceID: "2", note: "", model: scene.model) { true }
        let command = try await scene.first()
        guard case .answerChiefItem(let answer)? = command.body else { Issue.record("Unexpected wire command"); return }
        #expect(answer.choiceID == "2")
        var reply = question.item
        reply.answeredMs = 4
        reply.choiceID = "2"
        try await scene.reply(command, item: reply)
        #expect(scene.answers.confirmedChief(in: scene.model) != nil)
    }
}

#if os(macOS)
@MainActor @Test func a4619_mountedHomeReviewArmsAndRetiresItsChoice() async throws {
    try await withQuestion { scene in
        let question = try #require(scene.list.chief.first)
        let prefix = "home.chief.\(question.recordID).\(question.item.itemID)."
        let list = PhoneHomeNeedsList(needs: PhoneHomeNeeds(scene.list, machines: []), tests: scene.home) {
            Issue.record("Unexpected navigation")
        }.frame(width: 284)
        let (window, view) = PhoneSnapshot.laidOutView(of: list, dynamicTypeSize: PhoneTheme.largestTextSize)
        defer { window.orderOut(nil) }
        @MainActor func node(_ suffix: String) -> A3012Node? {
            view.layoutSubtreeIfNeeded()
            return a3012Nodes(view).first { $0.id == prefix + suffix }
        }
        await phoneEventually("Review question") { node("review") != nil }
        #expect(node("choice.1") == nil)
        let started = ContinuousClock.now
        #expect(node("review")?.press() == true)
        await phoneEventually("Full question and choices") { node("body") != nil && node("choice.2") != nil }
        #expect(node("title") != nil && node("choice.1") != nil)
        await phoneEventually("Armed") { node("choice.1")?.object.isAccessibilityEnabled?() == true }
        #expect(started.duration(to: ContinuousClock.now) >= Duration.seconds(Limits.chiefAnswerArmDelay))
        let retained = try #require(node("choice.1"))
        #expect(node("review")?.press() == true)
        await phoneEventually("Collapsed") { node("choice.1") == nil }
        _ = retained.press()
        #expect(scene.answers.state.chiefSending.isEmpty)
        #expect(node("review")?.press() == true)
        await phoneEventually("Rearmed") { node("choice.2")?.object.isAccessibilityEnabled?() == true }
        #expect(await scene.log.commands.isEmpty)
        #expect(node("choice.2")?.press() == true)
        let command = try await scene.first()
        #expect(command.answerCurrentChiefItem.answer.choiceID == "2")
        var reply = question.item
        reply.answeredMs = 4
        reply.choiceID = "2"
        try await scene.reply(command, item: reply)
        #expect(scene.answers.confirmedChief(in: scene.model, homeVisit: scene.visit) != nil)
    }
}

@MainActor @Test func a4619_mountedNeedsYouChoiceUsesCheckedCommand() async throws {
    try await withQuestion { scene in
        scene.answers.testVisit(true)
        let question = try #require(scene.list.chief.first)
        let id = "needsYou.chief.\(question.recordID).\(question.item.itemID).choice.1"
        var actions = NeedsYouActions.none
        actions.submitChief = { item, choice, note, permits in
            scene.answers.answerChief(item, choiceID: choice, note: note, model: scene.model, permits: permits)
        }
        let notifier = LocalNotifier(model: scene.model, bundleIdentifier: nil, makeCenter: { nil })
        let screen = NeedsYouScreen(values: scene.list, actions: actions, answers: scene.answers, approvalSource: notifier)
            .environment(\.scenePhase, .active)
        let (window, view) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: .large)
        defer { window.orderOut(nil) }
        @MainActor func node() -> A3012Node? {
            view.layoutSubtreeIfNeeded()
            return a3012Nodes(view).first { $0.id == id }
        }
        await phoneEventually("Armed list choice") { node()?.object.isAccessibilityEnabled?() == true }
        #expect(node()?.press() == true)
        let command = try await scene.first()
        #expect(command.answerCurrentChiefItem.answer.choiceID == "1")
        var reply = question.item
        reply.answeredMs = 4
        reply.choiceID = "1"
        try await scene.publish(reply)
        try await scene.reply(command, item: reply)
        #expect(scene.answers.confirmedChief(in: scene.model) != nil)
    }
}
#endif
