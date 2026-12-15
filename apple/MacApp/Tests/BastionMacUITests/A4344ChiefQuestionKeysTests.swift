import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private struct A4344Question {
    let box: A959States
    let bench: A3003Bench
    let window: NSWindow
    let icon: NSView
    var key: String { bench.key(ChiefSamples.questionItemID) }

    init(_ host: A929Host? = nil) async throws {
        let clock = A959States()
        let scene = try A3003Bench(clock, connection: host?.connection)
        try await scene.front(ChiefSamples.questionItemID, clock)
        box = clock
        bench = scene
        window = try #require(scene.dashboard.presentationWindow)
        icon = try #require(find(scene.window.root, NeedsYouID.field("chief.keys")))
    }

    func event(_ text: String, _ flags: NSEvent.ModifierFlags = [], repeatKey: Bool = false) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                     windowNumber: window.windowNumber, context: nil,
                                     characters: text, charactersIgnoringModifiers: text, isARepeat: repeatKey, keyCode: 0))
    }

    func focus() throws {
        try #require(window.makeFirstResponder(nil))
        try #require(window.makeFirstResponder(icon))
        try #require(window.firstResponder === icon)
    }
}

@MainActor @Test func a4344_focusedNumberUsesTheDisplayedChoiceAndNoteOnlyOnce() async throws {
    let host = try await A929Host()
    defer { Task { await host.stop() } }
    await a3003Engine(host)
    let scene = try await A4344Question(host)
    let second = try scene.event("2")
    #expect(!scene.window.isVisible && scene.window.firstResponder !== scene.icon)
    #expect(!scene.icon.performKeyEquivalent(with: second))
    scene.bench.work.notes[scene.key] = "Show the total."
    try scene.focus()
    for text in ["0", "5", "9", "12", "\r", "\u{1B}"] {
        #expect(try !scene.icon.performKeyEquivalent(with: scene.event(text)))
    }
    for flags: NSEvent.ModifierFlags in [.shift, .control, .command, .option] {
        #expect(try !scene.icon.performKeyEquivalent(with: scene.event("2", flags)))
    }
    #expect(try !scene.icon.performKeyEquivalent(with: scene.event("2", repeatKey: true)))
    #expect(scene.bench.work.sending.isEmpty)
    #expect(scene.window.performKeyEquivalent(with: second))
    #expect(!scene.icon.performKeyEquivalent(with: second))
    try await a35Until("the original second choice with the current note") {
        await a3003Answers(host) == ["\(ChiefSamples.questionItemID) usd Show the total."]
    }
    try await a35Until("the answer completed") { scene.bench.work.sending.isEmpty }
    #expect(await a3003Answers(host).count == 1)
}

@MainActor @Test func a4344_nextNumberFocusesTheNoteAndFurtherDigitsCannotAnswer() async throws {
    let scene = try await A4344Question()
    let work = scene.bench.work
    work.notes[scene.key] = "My draft"
    try scene.focus()
    scene.window.firstResponder?.keyDown(with: try scene.event("4"))
    let first = try scene.event("1")
    #expect(!scene.icon.performKeyEquivalent(with: first))
    try await scene.bench.until("the original note has keyboard focus") {
        (scene.window.firstResponder as? NSTextView)?.string == "My draft"
    }
    #expect(!scene.icon.performKeyEquivalent(with: first))
    #expect(work.notes[scene.key] == "My draft" && work.sending.isEmpty && work.failed.isEmpty)
    try await scene.bench.front(ChiefSamples.resultItemID, scene.box)
    #expect(find(scene.bench.window.root, NeedsYouID.field("chief.keys")) == nil)
}

@MainActor @Test func a4344_unarmedCoveredReplacedOrInactiveQuestionsCannotUseTheFocusedNumber() async throws {
    let scene = try await A4344Question()
    let model = scene.bench.model
    let first = try scene.event("1")
    model.restartNeedsYouDelays()
    try scene.focus()
    #expect(!scene.icon.performKeyEquivalent(with: first))
    scene.box.advance(1)
    try #require(model.needsYouArmed(scene.key))
    let cover = NSView(frame: scene.bench.window.root.bounds)
    scene.bench.window.root.addSubview(cover)
    #expect(!scene.icon.performKeyEquivalent(with: first))
    cover.removeFromSuperview()
    model.needsYou.windowHidden = true
    #expect(!scene.icon.performKeyEquivalent(with: first))
    model.needsYou.windowHidden = false
    model.page = .overview
    model.page = .needsYou
    #expect(!scene.icon.performKeyEquivalent(with: first))
    try scene.focus()
    model.pickNeedsYou(scene.bench.key(ChiefSamples.resultItemID))
    model.pickNeedsYou(scene.key)
    #expect(!scene.icon.performKeyEquivalent(with: first))
    try scene.focus()
    scene.bench.hosts.items { $0[0].choices.swapAt(0, 1) }
    #expect(!scene.icon.performKeyEquivalent(with: first))
    #expect(try !scene.icon.performKeyEquivalent(with: scene.event("4")))
    #expect(scene.bench.work.sending.isEmpty && scene.bench.work.notes.isEmpty)
}

@MainActor @Test func a4344_ambiguousChoicesDoNotOfferAQuestionShortcut() async throws {
    let scene = try await A4344Question()
    let bench = scene.bench
    let id = ChiefSamples.questionItemID
    let original = try bench.chief(id).item
    for change in 0..<3 {
        var item = original
        switch change {
        case 0: item.choices[1].choiceID = item.choices[0].choiceID
        case 1: item.choices[1].label = item.choices[0].label
        default: item.choices[0].choiceID = ""
        }
        bench.hosts.items { $0[0] = item }
        bench.work.refresh()
        #expect(try !bench.chief(id).hasQuestionKeys)
    }
    try await bench.until("ambiguous choices leave the manual controls alone") {
        find(bench.window.root, NeedsYouID.field("chief.keys")) == nil
    }
    #expect(bench.work.sending.isEmpty && bench.work.failed.isEmpty)
}
