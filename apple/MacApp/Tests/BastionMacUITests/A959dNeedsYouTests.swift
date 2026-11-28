import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A959d, what A959c's check found: a card drawn anew when the
// tab crosses 820 wide (both ways) can be answered after its delay; a card
// that moves sideways waits its delay again; the owner's own scroll moves no
// card; the agent's and the host's words show their hidden characters. On the
// scripted hosts of A959NeedsYouTests, never on the screen.

/// The group of the Dashboard's tab.
@MainActor
private func a959dGroup(_ window: FixtureDock) throws -> String {
    try #require(window.view.model.group(holding: DashboardController.panelID)).id
}

/// Lays the window out until `done` holds.
@MainActor
private func a959dUntil(_ window: FixtureDock, _ what: String, _ done: @MainActor () -> Bool) async throws {
    try await waitUntil(what, seconds: 30) {
        window.root.layoutSubtreeIfNeeded()
        return done()
    }
}

@MainActor @Test func a959d_aCardDrawnAnewAcross820WideIsAnsweredAfterItsDelayBothWays() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box)
    let host = try await A929Host()
    window.connect(host.connection)
    let model = dashboard.model
    let sends = a959CountSends(model)
    do {
        // Narrow, then the Dashboard's group fills the window: from under the list to beside it.
        #expect(dashboard.view.bounds.width < NeedsYouMetrics.splitFrom)
        let ask = try await a959Front(window, dashboard, box, "c-ask")
        let key = NeedsYouKey.request(ask.agent.hostID, "c-ask", "req-a")
        let narrow = try #require(model.needsYou.shown[key]?.token)
        let group = try a959dGroup(window)
        window.view.change { $0.maximize(group) }
        try await a959dUntil(window, "the card drawn beside the list") {
            dashboard.view.bounds.width >= NeedsYouMetrics.splitFrom && model.needsYou.shown[key].map { $0.token != narrow } == true
        }
        // The new card waits its delay, then takes the click; the old one's going left it there.
        let wide = try a959Item(dashboard, "c-ask")
        #expect(!model.perform(try a959Button(wide, "Deny").action, for: wide))
        box.advance(1)
        #expect(model.needsYou.shown[key] != nil)
        #expect(model.perform(try a959Button(wide, "Deny").action, for: wide))
        #expect(sends.count == 1)

        // Wide, then back to its group: from beside the list to under it.
        let engine = try await a959Front(window, dashboard, box, "c-engine")
        let engineKey = NeedsYouKey.request(engine.agent.hostID, "c-engine", "req-e")
        let besides = try #require(model.needsYou.shown[engineKey]?.token)
        window.view.change { $0.restore() }
        try await a959dUntil(window, "the card drawn under the list") {
            dashboard.view.bounds.width < NeedsYouMetrics.splitFrom && model.needsYou.shown[engineKey].map { $0.token != besides } == true
        }
        let under = try a959Item(dashboard, "c-engine")
        #expect(!model.perform(try a959Button(under, "Deny").action, for: under))
        // Under the list it may be below the fold (card A959g): the owner scrolls to it.
        try await a959dUntil(window, "its parts seen") { model.needsYou.seen[engineKey]?.count == 2 }
        try await a959ScrollIntoView(window, dashboard, engineKey)
        box.advance(1)
        #expect(model.perform(try a959Button(under, "Deny").action, for: under))
        #expect(sends.count == 2)
        try await a35Until("the two answers") { await a959Answers(host).count == 2 }
        #expect(await a959Answers(host) == ["c-ask req-a deny", "c-engine req-e deny"])
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}

@MainActor @Test func a959d_aCardThatMovesSidewaysWaitsItsDelayAgain() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box)
    let model = dashboard.model
    let sends = a959CountSends(model)
    // Wide: the Dashboard fills the window, the card in the centred column.
    let group = try a959dGroup(window)
    window.view.change { $0.maximize(group) }
    try await a959dUntil(window, "wide") { dashboard.view.bounds.width >= NeedsYouMetrics.splitFrom }
    let ask = try await a959Front(window, dashboard, box, "c-ask")
    let key = NeedsYouKey.request(ask.agent.hostID, "c-ask", "req-a")
    try await a959dUntil(window, "its buttons' place is known") { model.needsYou.places[key] != nil }
    let before = try #require(model.needsYou.places[key])
    #expect(model.needsYouArmed(key))
    // The window grows wider: the centred column, and the buttons with it, move sideways only.
    let nsWindow = try #require(window.dock.window)
    let size = try #require(nsWindow.contentView?.frame.size)
    nsWindow.setContentSize(NSSize(width: size.width + 300, height: size.height))
    // A window never shown lays its root out by hand.
    window.root.frame.size.width = size.width + 300
    try await a959dUntil(window, "the buttons moved sideways") {
        guard let place = model.needsYou.places[key] else { return false }
        return abs(place.x - before.x) > 0.5
    }
    #expect(abs((model.needsYou.places[key]?.y ?? 0) - before.y) <= 0.5, "sideways only")
    let drawn = try a959Item(dashboard, "c-ask")
    #expect(!model.perform(try a959Button(drawn, "Allow").action, for: drawn))
    #expect(sends.count == 0)
}

@MainActor @Test func a959d_theOwnersOwnScrollKeepsTheCardsPlaceInItsContentAndWaitsTheDelayAgain() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box)
    let model = dashboard.model
    let sends = a959CountSends(model)
    // Narrow: the page scrolls, the card under the list.
    let ask = try await a959Front(window, dashboard, box, "c-ask")
    let key = NeedsYouKey.request(ask.agent.hostID, "c-ask", "req-a")
    try await a959dUntil(window, "its buttons' place is known") { model.needsYou.places[key] != nil }
    let before = try #require(model.needsYou.places[key])
    // The owner scrolls the page a little, the card staying wholly in view (card A959g).
    let scroll = try a959ScrollView(dashboard)
    let clip = scroll.contentView
    let start = clip.bounds.origin.y
    clip.scroll(to: NSPoint(x: 0, y: max(0, start - 20)))
    scroll.reflectScrolledClipView(clip)
    try await a959dUntil(window, "scrolled") { clip.bounds.origin.y != start }
    #expect(model.needsYou.inView.contains(key))
    window.root.layoutSubtreeIfNeeded()
    // In the scrolled content the buttons did not move, but on the screen they did (card A959g, as the Agents
    // page): the card waits its delay again, then takes the click.
    #expect(model.needsYou.places[key] == before)
    try await a959dUntil(window, "the delay starts again") { !model.needsYouArmed(key) }
    box.advance(1)
    #expect(model.needsYouArmed(key))
    let drawn = try a959Item(dashboard, "c-ask")
    #expect(model.perform(try a959Button(drawn, "Deny").action, for: drawn))
    #expect(sends.count == 1)
}

@MainActor @Test func a959d_theAgentsAndTheHostsWordsShowTheirHiddenCharacters() {
    // A choice's label and a server's name, as the chat's card shows them.
    #expect(ChatRows.mark("Allow\u{200B} once") == "Allow⟨U+200B⟩ once")
    #expect(ChatRows.mark("notion\u{202E}moc") == "notion⟨U+202E⟩moc")
    #expect(ChatRows.mark("line\none\ttab") == "line\none\ttab")
    var request = a959Request("req-5", tool: "edit", input: #"{"path":"README.md"}"#, choices: [("c1", "Allow\u{200B} once", .allowOnce), ("c3", "Reject", .deny)])
    request.inputJson = #"{"path":"README.md"}"#
    var row = ApprovalRow(
        id: "approval-req-5", gapAbove: .none, requestID: "req-5", itemID: "tool-5",
        summary: ApprovalSummary(title: "Use edit", box: "{}", boxIsCommand: false, body: nil, detail: nil, hasHiddenSpace: true, inputCut: false),
        isFirst: true)
    row.buttons = ApprovalChoices.make(request)
    let buttons = NeedsYouItem.buttons(of: row, offReason: nil)
    #expect(buttons.first?.title == "Allow⟨U+200B⟩ once")
    // The note of long runs of spaces, from the words as the chat's card shows them.
    #expect(NeedsYouItem.notes(of: row).contains("This command holds long runs of spaces."))
}
