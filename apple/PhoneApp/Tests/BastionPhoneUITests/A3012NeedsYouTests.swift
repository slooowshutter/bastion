import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

#if os(macOS)
import AppKit
#endif

// Card A3012 (CONTRACTS-30.md 11.2 rule 1, as 10.4 and section 7): Chief's
// items on the phone's "Needs you". The three kinds, first and whole; each
// answer; the note that an answer needs; one send for a double tap and
// "Sending…" until the Mac answers; an item answered elsewhere. The answers
// go to a scripted send, then to the fixture host with Chief's sample, which
// answers as an engine would.

/// Holds a send until the test lets it go.
private actor A3012Gate {
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var open = false

    func wait() async {
        if open { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func release() {
        open = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

/// What a scripted send was given.
private actor A3012Sent {
    private(set) var answers: [String] = []
    func add(_ answer: String) { answers.append(answer) }
}

@MainActor
private func a3012Chief(_ itemID: String, in values: NeedsYouValues) throws -> NeedsYouChief {
    try #require(values.chief.first { $0.item.itemID == itemID })
}

// MARK: - First, whole, three kinds

@MainActor
@Test func a3012_chiefsThreeItemsComeFirstWholeAndOldestFirst() throws {
    let values = NeedsYouChiefSample.values()
    // The oldest first: the question (6 min), the result (3 min), the test (90 s).
    #expect(values.chief.map(\.item.itemID) == [ChiefSamples.questionItemID, ChiefSamples.resultItemID, ChiefSamples.testItemID])
    #expect(values.chief.map(\.item.kind) == [.question, .result, .test])
    #expect(values.chief.map(\.age) == ["6m", "3m", "1m"])
    // Each one whole: every word that the Mac gave, and where it is.
    let items = ChiefSamples.items()
    #expect(values.chief.map(\.item) == items)
    #expect(values.chief.map(\.title) == ["Which currency on the billing page?", "The result of beijing", "Test Ideas start a workspace"])
    #expect(values.chief.map { $0.place(manyMachines: false) } == ["tokyo · Bastion", "beijing · Bastion", "lima · Bastion"])
    #expect(values.chief.allSatisfy { $0.opensWorkspace })
    let test = try a3012Chief(ChiefSamples.testItemID, in: values)
    #expect(test.plan == "Ten things from the walk" && test.lane == "Ideas start a workspace" && test.opensPlan)
    // They count in the red count of the tab, with the agents stopped (10.4 rule 1), and lead its line.
    #expect(values.count == 4 && !values.isEmpty)
    #expect(values.summary == "3 things from Chief · 1 agent is stopped on you")
    #expect(values.summaryParts.map(\.tone) == [.chief, .stopped])
}

@Test func a3012_theWordsOfEachKindAndItsAnswers() {
    let items = ChiefSamples.items()
    let (question, result, test) = (items[0], items[1], items[2])
    // A question answers with its own choices, one tap each.
    #expect(NeedsYouChiefWords.answers(of: question).isEmpty)
    #expect(question.choices.map { NeedsYouChiefWords.label($0.choiceID, of: question) } == ["Euros", "Keep dollars", "Both, euros first"])
    // A result and a test: the answer that needs the note first, then the filled one.
    #expect(NeedsYouChiefWords.answers(of: result).map(\.title) == ["Something is wrong", "Looks right"])
    #expect(NeedsYouChiefWords.answers(of: result).map(\.filled) == [false, true])
    #expect(NeedsYouChiefWords.answers(of: test).map(\.title) == ["Does not work", "Works"])
    #expect(NeedsYouChiefWords.answers(of: test).map(\.choiceID) == ["does_not_work", "works"])
    // The contract's words when the Mac gives no label.
    var bare = result
    bare.choices = []
    #expect(NeedsYouChiefWords.answers(of: bare).map(\.title) == ["Something is wrong", "Looks right"])
    // The PR's words come from `ChiefLinks` (the follow-up of the security review).
    #expect(ChiefLinks.pullRequest(result.pullRequestURL)?.label == "PR #176")
    #expect(NeedsYouChiefWords.shown(result.pullRequestURL) == "github.com/bern-builds/bastion/pull/176")
    #expect(ChiefLinks.pullRequest("https://example.com/x")?.label == "example.com")
}

@Test func a3012_theNoteThatAnAnswerNeeds() {
    let items = ChiefSamples.items()
    let (question, result, test) = (items[0], items[1], items[2])
    // Section 7 rule 2: "wrong" needs a note. Rule 3: a question answered with no choice needs one. 8.5: "does_not_work".
    #expect(NeedsYouChiefWords.needsNote(result, choiceID: "wrong") && !NeedsYouChiefWords.needsNote(result, choiceID: "right"))
    #expect(NeedsYouChiefWords.needsNote(test, choiceID: "does_not_work") && !NeedsYouChiefWords.needsNote(test, choiceID: "works"))
    #expect(NeedsYouChiefWords.needsNote(question, choiceID: "") && !NeedsYouChiefWords.needsNote(question, choiceID: "eur"))
    #expect(NeedsYouChiefWords.answers(of: result).map(\.needsNote) == [true, false])
}

@MainActor
@Test func a3012_theSheetOfTheOwnersWordsSaysWhereTheyGo() throws {
    let values = NeedsYouChiefSample.values()
    let question = try a3012Chief(ChiefSamples.questionItemID, in: values)
    let result = try a3012Chief(ChiefSamples.resultItemID, in: values)
    let test = try a3012Chief(ChiefSamples.testItemID, in: values)
    #expect(NeedsYouChiefWords.note(question, choiceID: "").title == "Your answer")
    #expect(NeedsYouChiefWords.note(question, choiceID: "").ask == "Which currency on the billing page?")
    #expect(NeedsYouChiefWords.note(result, choiceID: "wrong").title == "Something is wrong")
    #expect(NeedsYouChiefWords.note(result, choiceID: "wrong").ask == "What is wrong in the result of beijing?")
    #expect(NeedsYouChiefWords.note(test, choiceID: "does_not_work").ask == "What goes wrong in “Ideas start a workspace”?")
    #expect(NeedsYouChiefWords.note(test, choiceID: "does_not_work").hint.contains("agent of the lane"))
    // The test item's own sheet keeps its words.
    let words = NeedsYouNoteWords.doesNotWork(
        NeedsYouTest(
            recordID: "r", workspaceID: "w", itemID: "i", title: "Test the three admin charts", workspace: "Admin charts", project: "fitfight",
            link: .none, steps: [], expect: "", machine: .home, progressMs: 0))
    #expect(words.title == "Does not work" && words.ask == "What goes wrong in “Test the three admin charts”?")
}

#if os(macOS)
@MainActor
@Test func a3012_chiefsGroupIsDrawnFirst() throws {
    // Chief's mark of the head "From Chief" sits right under the head of the tab, before any other group.
    let values = NeedsYouChiefSample.values()
    let png = try PhoneSnapshot.png(drawing: NeedsYouScreen(values: values))
    let bitmap = try #require(NSBitmapImageRep(data: png))
    let accent = try #require(NSColor(PhoneTheme.Color.accent).usingColorSpace(.deviceRGB))
    var marked = 0
    for y in stride(from: 390, to: 470, by: 2) {
        for x in stride(from: 60, to: 150, by: 2) {
            guard let color = bitmap.colorAt(x: x, y: y) else { continue }
            if abs(color.redComponent - accent.redComponent) < 0.05 && abs(color.greenComponent - accent.greenComponent) < 0.05
                && abs(color.blueComponent - accent.blueComponent) < 0.05
            {
                marked += 1
            }
        }
    }
    #expect(marked > 20, "the mark of Chief's group under the head: \(marked) points")
    // Without Chief's items, nothing of Chief is there.
    var none = values
    none.chief = []
    #expect(try PhoneSnapshot.png(drawing: NeedsYouScreen(values: none)) != png)
}
#endif

// MARK: - The answers

@MainActor
@Test func a3012_aChoiceGoesOnceSaysSendingAndTheItemLeavesForGood() async throws {
    let answers = NeedsYouAnswers()
    let gate = A3012Gate()
    let sent = A3012Sent()
    let send: @Sendable (String, String, String) async throws -> Void = { itemID, choiceID, note in
        await sent.add("\(itemID) \(choiceID) [\(note)]")
        await gate.wait()
    }
    let question = try a3012Chief(ChiefSamples.questionItemID, in: NeedsYouChiefSample.values())
    answers.answerChief(question, choiceID: "eur", note: "", send: send, listed: { true })
    // A double tap: the second does nothing.
    answers.answerChief(question, choiceID: "eur", note: "", send: send, listed: { true })
    answers.answerChief(question, choiceID: "usd", note: "", send: send, listed: { true })
    await phoneEventually("the answer is on its way") { await sent.answers.count == 1 }
    // "Sending…" on that choice until the Mac answers; the card stays in its place.
    var values = NeedsYouChiefSample.values(answers: answers.state)
    #expect(try a3012Chief(ChiefSamples.questionItemID, in: values).sending == "eur")
    #expect(values.chief.first?.item.itemID == ChiefSamples.questionItemID)
    await gate.release()
    await phoneEventually("the Mac took it") { answers.state.chiefSending.isEmpty }
    #expect(await sent.answers == ["\(ChiefSamples.questionItemID) eur []"])
    // Taken: it leaves, also while the Mac still lists it (its event may come after its answer).
    values = NeedsYouChiefSample.values(answers: answers.state)
    #expect(values.chief.map(\.item.itemID) == [ChiefSamples.resultItemID, ChiefSamples.testItemID])
    #expect(answers.state.chiefFailed.isEmpty)
    // An item is answered once: a later tap sends nothing.
    answers.answerChief(question, choiceID: "usd", note: "", send: send, listed: { true })
    #expect(await sent.answers.count == 1)
}

@MainActor
@Test func a3012_anAnswerThatNeedsTheNoteGoesOnlyWithIt() async throws {
    let answers = NeedsYouAnswers()
    let sent = A3012Sent()
    let send: @Sendable (String, String, String) async throws -> Void = { itemID, choiceID, note in await sent.add("\(itemID) \(choiceID) [\(note)]") }
    let values = NeedsYouChiefSample.values()
    let result = try a3012Chief(ChiefSamples.resultItemID, in: values)
    // "Something is wrong" with no words: nothing goes, and the card says what it needs.
    answers.answerChief(result, choiceID: "wrong", note: "  \n ", send: send, listed: { true })
    #expect(answers.state.chiefSending.isEmpty)
    #expect(answers.state.chiefFailed[result.key] == "Say what is wrong first: your note goes to Chief.")
    #expect(try a3012Chief(ChiefSamples.resultItemID, in: NeedsYouChiefSample.values(answers: answers.state)).failure != nil)
    // With them: the words go, without the white space around them.
    answers.answerChief(result, choiceID: "wrong", note: "  It still drops the cookie on Safari.\n", send: send, listed: { true })
    await phoneEventually("sent") { answers.state.chiefAnswered.contains(result.key) }
    // "Looks right" needs none.
    let test = try a3012Chief(ChiefSamples.testItemID, in: values)
    answers.answerChief(test, choiceID: "works", note: "", send: send, listed: { true })
    // A question with no choice is answered with the owner's words alone.
    var question = try a3012Chief(ChiefSamples.questionItemID, in: values)
    question.item.choices = []
    answers.answerChief(question, choiceID: "", note: "", send: send, listed: { true })
    #expect(answers.state.chiefFailed[question.key] == "Write your answer first: it goes to Chief.")
    answers.answerChief(question, choiceID: "", note: "Euros, two decimals.", send: send, listed: { true })
    await phoneEventually("all three sent") { answers.state.chiefAnswered.count == 3 }
    #expect(
        Set(await sent.answers) == [
            "\(ChiefSamples.resultItemID) wrong [It still drops the cookie on Safari.]", "\(ChiefSamples.testItemID) works []",
            "\(ChiefSamples.questionItemID)  [Euros, two decimals.]",
        ])
    #expect(answers.state.chiefFailed.isEmpty)
}

@MainActor
@Test func a3012_aRefusalShowsOnTheCardAndAnotherTryGoes() async throws {
    let answers = NeedsYouAnswers()
    let refuse: @Sendable (String, String, String) async throws -> Void = { _, _, _ in
        throw CommandError(code: .invalidArgument, message: "This item has no such choice.")
    }
    let question = try a3012Chief(ChiefSamples.questionItemID, in: NeedsYouChiefSample.values())
    answers.answerChief(question, choiceID: "eur", note: "", send: refuse, listed: { true })
    await phoneEventually("refused") { answers.state.chiefFailed[question.key] != nil }
    #expect(answers.state.chiefFailed[question.key] == "Not taken: This item has no such choice.")
    #expect(answers.state.chiefSending.isEmpty)
    // No connection to its Mac: the card says so.
    answers.answerChief(question, choiceID: "eur", note: "", send: nil, listed: { true })
    #expect(answers.state.chiefFailed[question.key] == "Your answer did not reach Home Mac. Try again.")
    // It takes an answer again.
    answers.answerChief(question, choiceID: "usd", note: "", send: { _, _, _ in }, listed: { true })
    await phoneEventually("taken") { answers.state.chiefAnswered.contains(question.key) }
    #expect(answers.state.chiefFailed[question.key] == nil)
}

@MainActor
@Test func a3012_anItemAnsweredElsewhereLeavesAtOnce() async throws {
    var host = NeedsYouChiefSample.host
    var item = ChiefSamples.items()[0]
    item.choiceID = "usd"
    item.answeredMs = ChiefSamples.nowMs
    // The Mac publishes it once more, answered (2.3): it leaves at once.
    host.work.chief.fold(item)
    var values = NeedsYouValues.of(hosts: [host], facts: [:], answers: NeedsYouAnswerState(), now: NeedsYouChiefSample.now)
    #expect(values.chief.map(\.item.itemID) == [ChiefSamples.resultItemID, ChiefSamples.testItemID])
    #expect(values.count == 2)

    // An answer of this phone on its way meanwhile keeps its card, saying "Sending…", until the Mac answers.
    let answers = NeedsYouAnswers()
    let gate = A3012Gate()
    let question = try a3012Chief(ChiefSamples.questionItemID, in: NeedsYouChiefSample.values())
    answers.answerChief(
        question, choiceID: "eur", note: "",
        send: { _, _, _ in
            await gate.wait()
            throw CommandError(code: .failedPrecondition, message: "This item is answered already.")
        }, listed: { false })
    values = NeedsYouValues.of(hosts: [host], facts: [:], answers: answers.state, now: NeedsYouChiefSample.now)
    #expect(values.chief.first?.item.itemID == ChiefSamples.questionItemID && values.chief.first?.sending == "eur")
    // The Mac refused it for that alone: no error, and the item is gone.
    await gate.release()
    await phoneEventually("the Mac answered") { answers.state.chiefSending.isEmpty }
    #expect(answers.state.chiefFailed.isEmpty)
    values = NeedsYouValues.of(hosts: [host], facts: [:], answers: answers.state, now: NeedsYouChiefSample.now)
    #expect(!values.chief.contains { $0.item.itemID == ChiefSamples.questionItemID })
}

@MainActor
@Test func a3012_theLineUnderTheTitle() {
    var values = NeedsYouChiefSample.values()
    #expect(values.summary == "3 things from Chief · 1 agent is stopped on you")
    values.asks = []
    #expect(values.summary == "3 things from Chief" && values.count == 3)
    values.chief = Array(values.chief.prefix(1))
    #expect(values.summary == "1 thing from Chief" && values.count == 1)
    values.setups = [
        NeedsYouSetup(recordID: "r", workspaceID: "w", workspace: "Stripe checkout", project: "fitfight", cause: "Setup", age: "2m", machine: .home)
    ]
    #expect(values.summary == "1 thing from Chief · 1 more thing can wait")
    // With no item of Chief, the line of before.
    values.chief = []
    #expect(values.summary == "No agent is stopped on you · 1 thing can wait")
    values.setups = []
    #expect(values.summary == "Nothing waits on you" && values.isEmpty)
}

#if DEBUG || targetEnvironment(simulator)
// MARK: - Through the fixture host

@MainActor
@Test func a3012_theAnswersGoToTheMacAndItsItemsLeave() async throws {
    let keys = try FixtureHost.keys()
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let folder = try FixtureHost.folder(in: temp.url)
    let world = FixtureWorld(chief: true)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { _ in FixtureDialer(world: world) }, hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    await phoneEventually("the fixture holds Chief's items") { model.hosts.first?.state == .ready && model.hosts.first?.work.chief.items.count == 3 }
    let answers = NeedsYouAnswers()
    func values() -> NeedsYouValues { NeedsYouValues.of(hosts: model.hosts, facts: model.chatFacts, answers: answers.state, now: Date()) }
    #expect(values().chief.map(\.item.itemID) == [ChiefSamples.questionItemID, ChiefSamples.resultItemID, ChiefSamples.testItemID])
    #expect(values().count == values().asks.count + 3)

    // A choice of the question, then "Something is wrong" with its note, then "Works".
    let question = try a3012Chief(ChiefSamples.questionItemID, in: values())
    answers.answerChief(question, choiceID: "usd", note: "", model: model)
    answers.answerChief(question, choiceID: "usd", note: "", model: model)
    await phoneEventually("the question is answered") { answers.state.chiefAnswered.contains(question.key) }
    let result = try a3012Chief(ChiefSamples.resultItemID, in: values())
    answers.answerChief(result, choiceID: "wrong", note: "It drops the cookie on Safari.", model: model)
    let test = try a3012Chief(ChiefSamples.testItemID, in: values())
    answers.answerChief(test, choiceID: "works", note: "", model: model)
    await phoneEventually("the Mac lists no open item") { model.hosts.first?.work.chief.items.isEmpty == true && answers.state.chiefSending.isEmpty }
    #expect(answers.state.chiefFailed.isEmpty)
    #expect(values().chief.isEmpty)
    // "Works" moved the lane of the test: its step is done and its PR is open (8.5 step 5). The plan's event follows the item's.
    await phoneEventually("the lane of the test is in review") {
        model.hosts.first?.work.chief.plan(ChiefSamples.planID)?.lanes.first { $0.laneID == ChiefSamples.ideasLaneID }?.state == .inReview
    }
    await model.stop()
}

@Test func a3012_withChiefTheFixtureListsTheWorkspacesThatItsItemsName() {
    var snapshot = BNHostSnapshot()
    var project = BNProject()
    project.projectID = "proj-fixture"
    project.name = "bastion"
    snapshot.projects = [project]
    // No item of Chief: nothing more.
    var plain = snapshot
    NeedsYouFixture.addChiefPlaces(to: &plain, nowMs: ChiefSamples.nowMs)
    #expect(plain.workspaces.isEmpty)
    snapshot.chiefItems = ChiefSamples.items()
    NeedsYouFixture.addChiefPlaces(to: &snapshot, nowMs: ChiefSamples.nowMs)
    #expect(snapshot.workspaces.map(\.name) == ["beijing", "tokyo", "lima"])
    #expect(snapshot.workspaces.allSatisfy { $0.projectID == "proj-fixture" && $0.state == .ready })
    #expect(snapshot.workspaces.map(\.level) == [.chiefSteers, .chiefDrafts, .chiefSteers])
    // Again: none twice.
    NeedsYouFixture.addChiefPlaces(to: &snapshot, nowMs: ChiefSamples.nowMs)
    #expect(snapshot.workspaces.count == 3)
}
#endif

#if os(macOS)
// MARK: - A tap on the screen

/// One element of the screen as VoiceOver reads it.
@MainActor
private struct A3012Node {
    let object: AnyObject

    var children: [A3012Node] { ((object.accessibilityChildren?() ?? nil) ?? []).map { A3012Node(object: $0 as AnyObject) } }
    var id: String? { object.accessibilityIdentifier?() ?? nil }
    func press() -> Bool { object.accessibilityPerformPress?() ?? false }
}

/// The elements under `root`, read while the app is read as by VoiceOver (`AXEnhancedUserInterface`): only then does
/// SwiftUI make them. The app's own value is back after.
@MainActor
private func a3012Nodes(_ root: NSView) -> [A3012Node] {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    for _ in 0..<100 where (root.accessibilityChildren() ?? []).isEmpty {
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        root.layoutSubtreeIfNeeded()
    }
    var nodes: [A3012Node] = []
    var queue = [A3012Node(object: root)]
    while !queue.isEmpty {
        let next = queue.removeFirst()
        nodes.append(next)
        queue += next.children
    }
    return nodes
}

/// What the screen's actions were asked.
@MainActor
private final class A3012Asked {
    var answers: [String] = []
    var opened: [String] = []
}

@MainActor
@Test func a3012_aTapOnAnAnswerOfAnItemReachesAnswerChief() throws {
    let asked = A3012Asked()
    let actions = NeedsYouActions(
        openChat: { _ in }, openSetup: { _ in }, answer: { _, _, _ in },
        answerChief: { chief, choiceID, note in asked.answers.append("\(chief.item.itemID) \(choiceID) [\(note)]") },
        openWorkspace: { recordID, workspaceID in asked.opened.append("\(recordID) \(workspaceID)") })
    // Tall enough that all three cards are laid out.
    let screen = NeedsYouScreen(values: NeedsYouChiefSample.values(), actions: actions)
        .environment(\.phoneStillPicture, true)
        .preferredColorScheme(.dark)
    let frame = NSRect(x: 0, y: 0, width: PhoneSnapshot.points.width, height: 2400)
    let hosting = NSHostingView(rootView: screen)
    let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    window.contentView = hosting
    hosting.frame = frame
    defer { withExtendedLifetime(window) {} }
    hosting.layoutSubtreeIfNeeded()

    let card = { (itemID: String) in "needsYou.chief.\(NeedsYouChiefSample.recordID).\(itemID)" }
    func press(_ id: String) -> Bool {
        guard let node = a3012Nodes(hosting).first(where: { $0.id == id }) else {
            Issue.record("no element \(id)")
            return false
        }
        return node.press()
    }
    // A choice of the question, "Looks right" of the result, "Works" of the test: each one answer, with no words.
    #expect(press(card(ChiefSamples.questionItemID) + ".choice.eur"))
    #expect(press(card(ChiefSamples.resultItemID) + ".right"))
    #expect(press(card(ChiefSamples.testItemID) + ".works"))
    #expect(
        asked.answers == [
            "\(ChiefSamples.questionItemID) eur []", "\(ChiefSamples.resultItemID) right []", "\(ChiefSamples.testItemID) works []",
        ])
    // "Something is wrong" needs the note: it opens its sheet, and answers nothing yet.
    #expect(press(card(ChiefSamples.resultItemID) + ".wrong"))
    #expect(asked.answers.count == 3)
    // The workspace that an item names opens from it, on its Mac.
    #expect(press(card(ChiefSamples.questionItemID) + ".workspace"))
    #expect(asked.opened == ["\(NeedsYouChiefSample.recordID) \(ChiefSamples.draftedWorkspaceID)"])
}
#endif
