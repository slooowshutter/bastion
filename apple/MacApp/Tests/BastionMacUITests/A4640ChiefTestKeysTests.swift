import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private struct A4640Flask {
    let clock: A959States
    let scene: A3003Bench
    let item: BNChiefItem
    let window: NSWindow
    let icon: NSView
    var key: String { scene.key(item.itemID) }

    init(_ host: A929Host? = nil, edit: (inout BNChiefItem) -> Void = { _ in }) async throws {
        let box = A959States()
        let bench = try A3003Bench(box, connection: host?.connection)
        var test = try #require(ChiefSamples.items(nowMs: a959NowMs).first { $0.kind == .test })
        test.itemID = BastionID.make()
        test.threadID = BastionID.make()
        test.workspaceID = BastionID.make()
        edit(&test)
        bench.hosts.items { $0 = [test] }
        bench.work.refresh()
        try await bench.front(test.itemID, box)
        clock = box
        scene = bench
        item = test
        window = try #require(bench.dashboard.presentationWindow)
        icon = try #require(find(bench.window.root, NeedsYouID.field("chief.keys")))
    }

    func event(_ flags: NSEvent.ModifierFlags = .command, repeating: Bool = false, in other: NSWindow? = nil) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                     windowNumber: (other ?? window).windowNumber, context: nil, characters: "\r",
                                     charactersIgnoringModifiers: "\r", isARepeat: repeating, keyCode: returnKeyCode))
    }

    func focus() throws {
        try #require(window.makeFirstResponder(nil))
        try #require(window.makeFirstResponder(icon))
        try #require(window.firstResponder === icon)
    }
}

@MainActor @Test func a4640_focusedFlaskSendsWorksOnceAndWaitsForConfirmation() async throws {
    let host = try await A929Host()
    defer { Task { await host.stop() } }
    await a3003Engine(host)
    let test = try await A4640Flask(host)
    let work = test.scene.work
    let send = try test.event()
    #expect(test.icon.accessibilityHelp()?.contains("Command-Return") == true)
    #expect(!test.icon.performKeyEquivalent(with: send))
    await host.host.hold { if case .answerChiefItem? = $0.body { true } else { false } }
    work.notes[test.key] = ""
    try test.focus()
    #expect(test.window.performKeyEquivalent(with: send))
    #expect(!test.icon.performKeyEquivalent(with: send))
    try await a35Until("one Works answer without a note") {
        await a3003Answers(host) == ["\(test.item.itemID) works"]
    }
    #expect(work.sending[test.key] != nil && work.done.isEmpty)
    test.scene.hosts.answered(test.item.itemID)
    work.refresh()
    await host.host.release()
    try await a35Until("Works confirmed in Done today") { work.done.first?.how == "Works" }
    #expect(work.done.count == 1 && work.sending.isEmpty && work.failed.isEmpty)
    #expect(await a3003Answers(host).count == 1)
}

@MainActor @Test func a4640_onlyEmptyDraftAndPlainCommandReturnOnThisFlaskCanSubmit() async throws {
    let test = try await A4640Flask()
    let work = test.scene.work
    let send = try test.event()
    try test.focus()
    for flags: NSEvent.ModifierFlags in [[], .control, [.command, .shift], [.command, .option]] {
        #expect(try !test.icon.performKeyEquivalent(with: test.event(flags)))
    }
    #expect(try !test.icon.performKeyEquivalent(with: test.event(repeating: true)))
    let other = NSWindow(contentRect: test.window.frame, styleMask: .titled, backing: .buffered, defer: false)
    #expect(try !test.icon.performKeyEquivalent(with: test.event(in: other)))
    for draft in [" ", "\n", "Still broken"] {
        work.notes[test.key] = draft
        #expect(!test.icon.performKeyEquivalent(with: send))
        #expect(work.notes[test.key] == draft)
    }
    work.notes[test.key] = nil
    try #require(test.window.makeFirstResponder(nil))
    #expect(!test.icon.performKeyEquivalent(with: send))
    #expect(work.sending.isEmpty && work.failed.isEmpty && work.done.isEmpty)
}

@MainActor @Test func a4640_aStaleCoveredOrUnarmedTestCannotSubmitWorks() async throws {
    let test = try await A4640Flask()
    let model = test.scene.model
    let send = try test.event()
    model.restartNeedsYouDelays()
    try test.focus()
    #expect(!test.icon.performKeyEquivalent(with: send))
    test.clock.advance(1)
    try #require(model.needsYouArmed(test.key))
    let cover = NSView(frame: test.scene.window.root.bounds)
    test.scene.window.root.addSubview(cover)
    #expect(!test.icon.performKeyEquivalent(with: send))
    cover.removeFromSuperview()
    model.page = .overview
    model.page = .needsYou
    #expect(!test.icon.performKeyEquivalent(with: send))
    try test.focus()
    test.scene.hosts.items { $0[0].body += " Updated" }
    #expect(!test.icon.performKeyEquivalent(with: send))
    test.scene.hosts.items { $0 = [test.item, test.item] }
    #expect(!test.icon.performKeyEquivalent(with: send))
    test.scene.hosts.items { $0 = [test.item] }
    model.noteNeedsYouWindow(visible: false)
    #expect(!test.icon.performKeyEquivalent(with: send))
    #expect(test.scene.work.sending.isEmpty && test.scene.work.failed.isEmpty)
}

@MainActor @Test func a4640_incompleteOrMislabelledChoicesCannotOfferWorks() async throws {
    for edit: (inout BNChiefItem) -> Void in [
        { $0.choices.removeLast() },
        { $0.choices[0].label = "Does not work"; $0.choices[1].label = "Works" }
    ] {
        let test = try await A4640Flask(edit: edit)
        try test.focus()
        #expect(test.icon.accessibilityHelp()?.contains("Command-Return") == false)
        #expect(try !test.icon.performKeyEquivalent(with: test.event()))
        #expect(test.scene.work.sending.isEmpty && test.scene.work.done.isEmpty)
    }
}
