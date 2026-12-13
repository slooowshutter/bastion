import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3549Panel(
    _ setup: A710Setup, available: Bool = true, change: (inout NeedsYouValues) -> Void = { _ in },
    open: @escaping @MainActor () -> Void = {}, back: @escaping @MainActor () -> Void = {}
) -> PhoneRailNeeds {
    let model = setup.model
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date())
    let cards = PhoneHomeNeedsChat.live(rows, model: model, allWaiting: true)
    var values = NeedsYouValues.of(hosts: model.hosts, facts: model.chatFacts, answers: .init(), now: Date())
    change(&values)
    return PhoneRailNeeds(
        values: values, cards: cards, waiting: PhoneHomeNeeds(values, machines: [], attention: cards),
        source: available ? setup.notifier : nil, open: open, back: back,
        chat: { $0.current(model, allWaiting: true) })
}

@MainActor @Test func a3549_allWaitsStayNamedButOnlyTheHomePreviewCanCheckRequests() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    #expect(a3549Panel(setup).status == "All clear")
    #expect(a3549Panel(setup, available: false).status == NeedsYouValues.notUpToDate)
    #expect(a3549Panel(setup, change: { $0.stale = true }).status == NeedsYouValues.notUpToDate)
    try await setup.upsert(.requiresAction, pending: 1)
    for index in 2...4 {
        var chat = phoneSnapshot(chat: "chat-\(index)", chatState: .requiresAction).chats[0]
        chat.activeMs = UInt64(index)
        chat.title = "Question \(index)"
        chat.pendingApprovals = 1
        try await setup.host.pushHostEvent(.with { $0.chatUpserted = chat })
    }
    await phoneEventually("every waiting chat") { a3549Panel(setup).values.count == 4 }
    let panel = a3549Panel(setup)
    #expect(panel.cards.map(\.title) == ["Tie-break rule", "Question 2", "Question 3", "Question 4"])
    let home = PhoneHomeNeedsChat.live(panel.cards.map(\.row), model: setup.model)
    #expect(home.map(\.chatID) == ["chat-1", "chat-2"])
    #expect(panel.actionable == Set(home.map(\.ref)))
    #expect(a3549Panel(setup, available: false).actionable.isEmpty)
    let fourth = try #require(panel.cards.last)
    #expect(panel.chat(fourth))
    let first = try #require(panel.cards.first)
    let duplicate = a3549Panel(setup, change: { $0.asks.append($0.asks[0]) })
    #expect(!duplicate.actionable.contains(first.ref))
    let wrong = a3549Panel(setup, change: { $0.asks[0].workspaceID = "elsewhere" })
    #expect(!wrong.actionable.contains(first.ref))
    try await setup.upsert(.requiresAction, pending: 2, lastSeq: 2)
    await phoneEventually("ambiguous request leaves direct actions") { !a3549Panel(setup).actionable.contains(first.ref) }
    #expect(!panel.chat(first))
    #expect(setup.model.chat == nil)
    #expect(await setup.answers().isEmpty)
}

#if os(macOS)
import AppKit

@MainActor @Observable private final class A3549Visible {
    var visible = true
}

private struct A3549Host: View {
    let visibility: A3549Visible
    let panel: PhoneRailNeeds
    var body: some View {
        if visibility.visible { panel } else { Color.clear }
    }
}

@MainActor @Test func a3549_dismissingTheNarrowPreviewCancelsItsWatchAndNeverAnswers() async throws {
    let request = a710_request(input: #"{"command":"swift test"}"#)
    let setup = try await A710Setup.make(session: a710_session(request), bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    await setup.host.hold("session:chat-1")
    try await setup.upsert(.requiresAction, pending: 1, lastSeq: 1)
    await phoneEventually("eligible request") { a3549Panel(setup).actionable.count == 1 }
    let visibility = A3549Visible()
    let panel = a3549Panel(setup, back: { visibility.visible = false })
    let first = try #require(panel.cards.first)
    let (window, view) = PhoneSnapshot.laidOutView(
        of: A3549Host(visibility: visibility, panel: panel)
            .frame(width: PhoneTheme.Drawer.width - PhoneTheme.Rail.width - PhoneTheme.Metric.tap, height: 480),
        dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    await phoneEventually("short watch borrowed") { setup.notifier.watch.isFollowed(first.ref) }
    let nodes = a3012Nodes(view)
    #expect(nodes.contains { $0.id == "rail.needs.open" })
    #expect(!nodes.contains { $0.id == "needsYou.allow" || $0.id == "needsYou.deny" })
    let back = try #require(nodes.first { $0.id == "rail.back" })
    #expect(back.press())
    await phoneEventually("watch released when dismissed") { !setup.notifier.watch.isFollowed(first.ref) }
    try await setup.host.release("session:chat-1")
    #expect(setup.model.chat == nil)
    #expect(await setup.answers().isEmpty)
}
#endif
