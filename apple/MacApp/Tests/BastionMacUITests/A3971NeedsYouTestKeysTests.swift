import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor
private struct A3971Card {
    let box: A959States
    let bench: A1712Bench
    let window: NSWindow
    let test: NeedsYouTest
    let icon: NSView

    init(_ host: A929Host? = nil) async throws {
        let box = A959States()
        let bench = try A1712Bench(box, connection: host?.connection)
        let test = try #require(bench.work.tests.first { $0.workspaceID == "w-alpha" && $0.item.id == "signup" })
        try await bench.front(test.id, box)
        self.box = box
        self.bench = bench
        self.window = try #require(bench.dashboard.presentationWindow)
        self.test = test
        self.icon = try #require(find(bench.window.root, NeedsYouID.field("test.keys")))
    }

    func event(_ text: String = "\r", _ flags: NSEvent.ModifierFlags = .command,
               repeating: Bool = false, in other: NSWindow? = nil) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: (other ?? window).windowNumber, context: nil,
            characters: text, charactersIgnoringModifiers: text, isARepeat: repeating,
            keyCode: text == "\r" ? returnKeyCode : escapeKey))
    }

    func focus() throws {
        try #require(window.makeFirstResponder(icon))
        try #require(window.firstResponder === icon)
    }
}

@MainActor @Test
func a3971_commandReturnOnTheFocusedIconUsesWorksOnlyOnce() async throws {
    let host = try await A929Host()
    do {
        let card = try await A3971Card(host)
        let key = try card.event()
        #expect(card.window.firstResponder !== card.icon)
        #expect(!card.icon.performKeyEquivalent(with: key))
        try card.focus()
        await host.host.hold { if case .answerTestItem? = $0.body { true } else { false } }
        #expect(card.window.performKeyEquivalent(with: key))
        #expect(card.bench.work.sending[card.test.id] != nil)
        #expect(!card.icon.performKeyEquivalent(with: key))
        try await a35Until("the host got Works") { await a1712Answers(host) == ["w-alpha signup works"] }
        await host.host.release()
        try await a35Until("the card finished sending") { card.bench.work.sending.isEmpty }
        #expect(await a1712Answers(host) == ["w-alpha signup works"])
    } catch {
        await host.host.release()
        await host.stop()
        throw error
    }
    await host.stop()
}

@MainActor @Test
func a3971_onlyPlainEscapeOpensTheNoteAndAnOpenNoteCannotSendWorks() async throws {
    let card = try await A3971Card()
    try card.focus()
    for flags: NSEvent.ModifierFlags in [[], [.command, .shift], [.command, .control], [.command, .option]] {
        #expect(try !card.icon.performKeyEquivalent(with: card.event("\r", flags)))
    }
    #expect(try !card.icon.performKeyEquivalent(with: card.event(repeating: true)))
    #expect(try !card.icon.performKeyEquivalent(with: card.event("\u{1B}", .command)))
    #expect(try !card.icon.performKeyEquivalent(with: card.event("\u{1B}", [], repeating: true)))
    #expect(card.bench.work.notes.isEmpty && card.bench.work.sending.isEmpty)
    card.window.firstResponder?.keyDown(with: try card.event("\u{1B}", []))
    let work = card.bench.work
    #expect(work.notes[card.test.id] == "")
    work.notes[card.test.id] = "The button stayed disabled."
    // Even before the next layout removes the icon, it cannot send over a draft.
    #expect(try !card.icon.performKeyEquivalent(with: card.event()))
    try await card.bench.until("the note replaces the shortcut target") {
        find(card.bench.window.root, NeedsYouID.field("test.keys")) == nil
    }
    #expect(work.notes[card.test.id] == "The button stayed disabled.")
    #expect(work.sending.isEmpty)
    work.cancelNote(card.test.id)
    #expect(work.notes.isEmpty)
}

@MainActor @Test
func a3971_anotherResponderWindowSelectionOrCoverCannotAnswer() async throws {
    let card = try await A3971Card()
    let key = try card.event()
    let model = card.bench.model
    try card.focus()
    let other = NSWindow(contentRect: card.window.frame, styleMask: .titled, backing: .buffered, defer: false)
    #expect(try !card.icon.performKeyEquivalent(with: card.event(in: other)))
    for control in [NSButton(), NSTextView()] as [NSView] {
        card.bench.window.root.addSubview(control)
        try #require(card.window.makeFirstResponder(control))
        #expect(!card.icon.performKeyEquivalent(with: key))
        #expect(try !card.icon.performKeyEquivalent(with: card.event("\u{1B}", [])))
        control.removeFromSuperview()
        try card.focus()
    }
    let cover = NSView(frame: card.bench.window.root.bounds)
    card.bench.window.root.addSubview(cover)
    #expect(!card.icon.performKeyEquivalent(with: key))
    cover.removeFromSuperview()
    model.needsYou.tooTall.insert(card.test.id)
    #expect(!card.icon.performKeyEquivalent(with: key))
    model.needsYou.tooTall.remove(card.test.id)
    model.needsYou.inView.remove(card.test.id)
    #expect(!card.icon.performKeyEquivalent(with: key))
    model.needsYou.inView.insert(card.test.id)
    model.pickNeedsYou(try #require(card.bench.work.tests.first { $0.id != card.test.id }).id)
    #expect(!card.icon.performKeyEquivalent(with: key))
    #expect(card.bench.work.sending.isEmpty && card.bench.work.notes.isEmpty)
}

@MainActor @Test
func a3971_delayAndStaleVisitOrLiveReviewAllRequireAnotherLook() async throws {
    let card = try await A3971Card()
    let model = card.bench.model
    let key = try card.event()
    model.restartNeedsYouDelays()
    try card.focus()
    #expect(!card.icon.performKeyEquivalent(with: key))
    card.box.advance(1)
    try #require(model.needsYouArmed(card.test.id))
    model.page = .overview
    model.page = .needsYou
    #expect(!card.icon.performKeyEquivalent(with: key))
    try #require(card.window.makeFirstResponder(nil))
    try card.focus()
    model.cameForward()
    #expect(!card.icon.performKeyEquivalent(with: key))
    try #require(card.window.makeFirstResponder(nil))
    try card.focus()
    card.bench.hosts.change("w-alpha") { $0.tests[0].steps = ["Try a different page."] }
    #expect(try !card.icon.performKeyEquivalent(with: card.event("\u{1B}", [])))
    #expect(!card.icon.performKeyEquivalent(with: key))
    #expect(card.bench.work.sending.isEmpty && card.bench.work.notes.isEmpty)
}
