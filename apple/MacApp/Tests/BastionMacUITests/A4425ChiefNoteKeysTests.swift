import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private struct A4425Card {
    let box: A959States
    let bench: A3003Bench
    let window: NSWindow
    let icon: NSView
    let key: String

    init(_ item: String, _ host: A929Host? = nil) async throws {
        let clock = A959States()
        let scene = try A3003Bench(clock, connection: host?.connection)
        try await scene.front(item, clock)
        box = clock
        bench = scene
        window = try #require(scene.dashboard.presentationWindow)
        icon = try #require(find(scene.window.root, NeedsYouID.field("chief.keys")))
        key = scene.key(item)
    }

    func event(_ text: String, _ flags: NSEvent.ModifierFlags = [], repeatKey: Bool = false) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                     windowNumber: window.windowNumber, context: nil, characters: text,
                                     charactersIgnoringModifiers: text, isARepeat: repeatKey,
                                     keyCode: text == "\r" ? returnKeyCode : text == "\u{1B}" ? escapeKey : 0))
    }

    func focus() throws {
        try #require(window.makeFirstResponder(nil))
        try #require(window.makeFirstResponder(icon))
        try #require(window.firstResponder === icon)
    }

    var noteKeys: NeedsYouChiefNoteKeys.Target? {
        find(bench.window.root, NeedsYouID.field("chief.note.keys")) as? NeedsYouChiefNoteKeys.Target
    }

    func focusQuestionNote(_ note: String) async throws -> NSView {
        bench.work.notes[key] = note
        try focus()
        let fourth = try event("4")
        try #require(icon.performKeyEquivalent(with: fourth))
        try await bench.until("the question's note editor has focus") {
            noteKeys?.editor?.string == note && window.firstResponder === noteKeys?.editor
        }
        return try #require(noteKeys)
    }
}

@MainActor @Test func a4425_onlyPlainEscapeOnTheFocusedFlaskMovesToTheExistingNoteWithoutAnswering() async throws {
    let card = try await A4425Card(ChiefSamples.testItemID)
    let work = card.bench.work
    work.notes[card.key] = "The badge stays grey."
    let escape = try card.event("\u{1B}")
    #expect(!card.icon.performKeyEquivalent(with: escape))
    try card.focus()
    #expect(try !card.icon.performKeyEquivalent(with: card.event("1")))
    #expect(try !card.icon.performKeyEquivalent(with: card.event("\r", .command)))
    #expect(try !card.icon.performKeyEquivalent(with: card.event("\u{1B}", .option)))
    #expect(try !card.icon.performKeyEquivalent(with: card.event("\u{1B}", repeatKey: true)))
    #expect(card.icon.performKeyEquivalent(with: escape))
    #expect(!card.icon.performKeyEquivalent(with: escape))
    try await card.bench.until("Escape focuses the existing test note") {
        (card.window.firstResponder as? NSTextView)?.string == "The badge stays grey."
    }
    #expect(card.noteKeys == nil)
    _ = card.window.performKeyEquivalent(with: try card.event("\r", .command))
    #expect(work.notes[card.key] == "The badge stays grey." && work.sending.isEmpty && work.failed.isEmpty)
    try await card.bench.front(ChiefSamples.resultItemID, card.box)
    #expect(find(card.bench.window.root, NeedsYouID.field("chief.keys")) == nil && card.noteKeys == nil)
    #expect(!card.icon.performKeyEquivalent(with: escape))
}

@MainActor @Test func a4425_theFlaskIgnoresUnarmedCoveredAndReplacedTests() async throws {
    let card = try await A4425Card(ChiefSamples.testItemID)
    let model = card.bench.model
    let escape = try card.event("\u{1B}")
    model.restartNeedsYouDelays()
    try card.focus()
    #expect(!card.icon.performKeyEquivalent(with: escape))
    card.box.advance(1)
    try #require(model.needsYouArmed(card.key))
    let cover = NSView(frame: card.bench.window.root.bounds)
    card.bench.window.root.addSubview(cover)
    #expect(!card.icon.performKeyEquivalent(with: escape))
    cover.removeFromSuperview()
    model.page = .overview
    model.page = .needsYou
    #expect(!card.icon.performKeyEquivalent(with: escape))
    try card.focus()
    card.bench.hosts.answered(ChiefSamples.testItemID)
    #expect(!card.icon.performKeyEquivalent(with: escape))
    #expect(card.window.firstResponder === card.icon && card.bench.work.sending.isEmpty)
}

@MainActor @Test func a4425_commandReturnSendsOnlyTheFocusedQuestionDraftOnce() async throws {
    let host = try await A929Host()
    defer { Task { await host.stop() } }
    await a3003Engine(host)
    let card = try await A4425Card(ChiefSamples.questionItemID, host)
    let note = "Show both totals."
    let send = try card.event("\r", .command)
    card.bench.work.notes[card.key] = note
    card.bench.layout()
    try card.focus()
    _ = card.window.performKeyEquivalent(with: send)
    #expect(card.bench.work.sending.isEmpty)
    let keys = try await card.focusQuestionNote(note)
    #expect(try !keys.performKeyEquivalent(with: card.event("\r")))
    #expect(try !keys.performKeyEquivalent(with: card.event("\r", [.command, .shift])))
    #expect(try !keys.performKeyEquivalent(with: card.event("\r", .command, repeatKey: true)))
    #expect(card.bench.work.sending.isEmpty)
    #expect(card.window.performKeyEquivalent(with: send))
    #expect(!keys.performKeyEquivalent(with: send))
    try await a35Until("the question was answered by the note alone") {
        await a3003Answers(host) == ["\(ChiefSamples.questionItemID)  \(note)"]
    }
    try await a35Until("the answer completed") { card.bench.work.sending.isEmpty }
    #expect(await a3003Answers(host).count == 1)
}

@MainActor @Test func a4425_anOldQuestionShortcutCannotAnswerFromAnotherNoteOrVisit() async throws {
    let card = try await A4425Card(ChiefSamples.questionItemID)
    let send = try card.event("\r", .command)
    let note = "Same words"
    let keys = try await card.focusQuestionNote(note)
    let model = card.bench.model
    model.needsYou.windowHidden = true
    #expect(!keys.performKeyEquivalent(with: send))
    model.needsYou.windowHidden = false
    model.pickNeedsYou(card.bench.key(ChiefSamples.testItemID))
    model.pickNeedsYou(card.key)
    #expect(!keys.performKeyEquivalent(with: send))
    try await card.bench.front(ChiefSamples.testItemID, card.box)
    let test = card.bench.key(ChiefSamples.testItemID)
    card.bench.work.notes[test] = note
    let flask = try #require(find(card.bench.window.root, NeedsYouID.field("chief.keys")))
    try #require(card.window.makeFirstResponder(flask))
    let escape = try card.event("\u{1B}")
    try #require(flask.performKeyEquivalent(with: escape))
    try await card.bench.until("the other note has the same text") {
        (card.window.firstResponder as? NSTextView)?.string == note && card.noteKeys == nil
    }
    #expect(!keys.performKeyEquivalent(with: send))
    _ = card.window.performKeyEquivalent(with: send)
    #expect(card.bench.work.sending.isEmpty && card.bench.work.failed.isEmpty)
}

@MainActor @Test func a4425_anOverlappingEditorWithTheSameWordsCannotUseTheNoteShortcut() async throws {
    let card = try await A4425Card(ChiefSamples.questionItemID)
    let keys = try await card.focusQuestionNote("Show both totals.")
    let original = try #require(card.window.firstResponder as? NSTextView)
    let other = NSTextView(frame: original.visibleRect)
    other.string = original.string
    original.addSubview(other)
    defer { other.removeFromSuperview() }
    try #require(card.window.makeFirstResponder(other))
    try #require(card.window.firstResponder === other && keys.window === card.window)
    try #require(other.visibleRect.intersects(keys.convert(keys.visibleRect, to: other)))
    try #require(card.bench.model.needsYouArmed(card.key))
    let send = try card.event("\r", .command)
    #expect(!keys.performKeyEquivalent(with: send))
    #expect(card.bench.work.sending.isEmpty && card.bench.work.failed.isEmpty)
}

@MainActor @Test func a4425_theSameFocusedNoteCanSendAfterTheResizeDelay() async throws {
    let host = try await A929Host()
    defer { Task { await host.stop() } }
    await a3003Engine(host)
    let card = try await A4425Card(ChiefSamples.questionItemID, host)
    let keys = try await card.focusQuestionNote("Show both totals.")
    let editor = try #require(card.window.firstResponder as? NSTextView)
    let send = try card.event("\r", .command)
    card.bench.model.restartNeedsYouDelays()
    #expect(!keys.performKeyEquivalent(with: send))
    #expect(card.bench.work.sending.isEmpty)
    card.box.advance(1)
    try #require(card.bench.model.needsYouArmed(card.key))
    try #require(card.window.firstResponder === editor)
    #expect(keys.performKeyEquivalent(with: send))
    try await a35Until("the focused editor can send after the resize delay") {
        await a3003Answers(host) == ["\(ChiefSamples.questionItemID)  Show both totals."]
    }
    try await a35Until("the answer completed") { card.bench.work.sending.isEmpty }
}
