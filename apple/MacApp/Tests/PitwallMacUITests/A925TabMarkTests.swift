import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A925: each chat's tab shows the state of its chat after its
// title, as the web's `DockTab` draws its `StateMark` (v11-graphite-dock.tsx
// 297, 1220): the arc while the agent works, the apricot dot while it needs
// the owner, the white dot for news, the red dot for an error, nothing when
// idle. The state is the one the workspaces list shows (A914), and the mark
// follows it in every group. Pictures go to `shotsDir`.

private let tieRule = Fixture.chatIDs[0]
private let review = Fixture.chatIDs[1]
private let badge = Fixture.chatIDs[2]

/// The id of a chat's tab (`DockChatHost.panelID`).
private func tab(_ chatID: String) -> String { "chat:\(chatID)" }

/// The turning arcs over the tabs of a dock, with their frames in the dock.
@MainActor
private func spinners(_ dock: DockView) -> [CGRect] {
    func all(_ view: NSView) -> [NSView] { view.subviews.flatMap { [$0] + all($0) } }
    return all(dock).compactMap { $0 as? DockTabSpinner }.filter { !$0.isHiddenOrHasHiddenAncestor }.map { $0.convert($0.bounds, to: dock) }
}

/// Where the mark of a tab lies in the dock, as its art places it. `nil`: no mark. Card A979b: from the tab's whole
/// room (`tabFrames`), where the art draws it; `tabRects` holds only its part that shows, which a scrolled strip cuts.
@MainActor
private func markRect(_ dock: DockView, _ panelID: String, tokens: StyleTokens) throws -> CGRect? {
    let panel = try #require(dock.panel(panelID))
    let group = try #require(dock.model.group(holding: panelID))
    let index = try #require(group.tabs.firstIndex(of: panelID))
    let view = try #require(dock.groupView(group.id))
    let rect = try #require(view.tabFrames[a925: index])
    return DockTabArt(tokens: tokens).markRect(of: panel, in: view.convert(rect, to: dock))
}

/// True when two colors are within 4 percent in each channel of sRGB.
private func near(_ a: NSColor?, _ b: NSColor) -> Bool {
    guard let a = a?.usingColorSpace(.sRGB), let b = b.usingColorSpace(.sRGB) else { return false }
    return abs(a.redComponent - b.redComponent) < 0.04 && abs(a.greenComponent - b.greenComponent) < 0.04 && abs(a.blueComponent - b.blueComponent) < 0.04
}

extension Array {
    /// The element at `index`, `nil` past the end.
    fileprivate subscript(a925 index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

// MARK: - The fixture's chats

@MainActor @Test func a925_eachChatTabShowsTheMarkOfItsChatsStateAsTheWebsDockTabDoes() throws {
    for theme in ["graphite", "cursor", "clay"] {
        let scene = try A905Scene(theme: theme)
        defer { scene.finish() }
        let dock = scene.dock
        let tokens = scene.style.tokens
        // The state of each chat, as the workspaces list has it (`ChatController.dot`).
        #expect(dock.panel(tab(tieRule))?.mark == .needsYou, "the approval waits for the owner")
        #expect(dock.panel(tab(review))?.mark == .working, "its agent works")
        #expect(dock.panel(tab(badge))?.mark == nil, "idle: nothing")

        // The tab is as wide as the web's: the title, `gap-2`, the mark.
        let art = DockTabArt(tokens: tokens)
        var bare = try #require(dock.panel(tab(tieRule)))
        bare.mark = nil
        let marked = try #require(dock.panel(tab(tieRule)))
        #expect(art.width(of: marked, front: true) == art.width(of: bare, front: true) + DockMetrics.tabSpacing + Theme.List.dot)

        // The apricot dot sits after the title, in the middle of the tab, before the close button.
        let png = try scene.png()
        let dot = try #require(try markRect(dock, tab(tieRule), tokens: tokens))
        let tieTab = try scene.tabRect(tab(tieRule))
        #expect(abs(dot.midY - tieTab.midY) < 0.5 && dot.maxX < art.closeRect(in: tieTab).minX)
        #expect(near(try scene.color(in: png, atDock: CGPoint(x: dot.midX, y: dot.midY)), Theme.Chat.approvalWarm), "\(theme): the apricot dot")

        // The arc of the working chat turns over its tab (behind the tab in front).
        let arc = try #require(try markRect(dock, tab(review), tokens: tokens))
        #expect(spinners(dock).contains { abs($0.minX - arc.minX) < 0.5 && abs($0.minY - arc.minY) < 0.5 && $0.width == Theme.List.arc })
        #expect(spinners(dock).count == 1)
        try png.write(to: shotsDir.appendingPathComponent("a925-tabs-\(theme).png"))

        // Two chats side by side (card A924): each tab keeps its mark, in its own group.
        scene.controller.splitChats()
        #expect(try scene.groupID(holding: tab(tieRule)) != scene.groupID(holding: tab(review)))
        #expect(dock.panel(tab(tieRule))?.mark == .needsYou && dock.panel(tab(review))?.mark == .working)
        let split = try scene.png()
        let splitDot = try #require(try markRect(dock, tab(tieRule), tokens: tokens))
        #expect(near(try scene.color(in: split, atDock: CGPoint(x: splitDot.midX, y: splitDot.midY)), Theme.Chat.approvalWarm))
        let splitArc = try #require(try markRect(dock, tab(review), tokens: tokens))
        #expect(spinners(dock).contains { abs($0.minX - splitArc.minX) < 0.5 && abs($0.minY - splitArc.minY) < 0.5 })
        try split.write(to: shotsDir.appendingPathComponent("a925-tabs-split-\(theme).png"))
    }
}

@MainActor @Test func a925_aHoveredTabShowsItsCloseButtonInPlaceOfItsMarkAndTheArcHidesUnderIt() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = scene.dock
    let arc = try #require(try markRect(dock, tab(review), tokens: scene.style.tokens))
    #expect(spinners(dock).count == 1)
    // The pointer over the tab of "Review before merge", behind the tab in front.
    let group = try #require(dock.groupView(try scene.groupID(holding: tab(review))))
    let point = group.convert(try scene.tab(tab(review)), from: dock)
    let moved = try #require(
        NSEvent.mouseEvent(
            with: .mouseMoved, location: group.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: scene.window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
    group.mouseMoved(with: moved)
    group.viewWillDraw()
    // The close button covers the end of the tab: the arc is not over it.
    let close = DockTabArt(tokens: scene.style.tokens).closeRect(in: try scene.tabRect(tab(review)))
    #expect(close.contains(CGPoint(x: arc.midX, y: arc.midY)))
    #expect(spinners(dock).isEmpty, "the arc hides under the close button")
    // The pointer leaves: the arc turns again.
    group.mouseExited(with: moved)
    group.viewWillDraw()
    #expect(spinners(dock).count == 1)
}

// MARK: - The mark follows the state

/// A chat of the sample workspace with no sample state: its state is its record's.
private func liveChat() -> PWChat {
    var chat = PWChat()
    chat.chatID = "chat-live"
    chat.workspaceID = Fixture.chatWorkspaceID
    chat.agent = "claude"
    chat.account = "a"
    chat.model = "opus"
    chat.title = "Live"
    // The oldest: its tab comes first, and it is not the chat in front.
    chat.createdMs = 1
    chat.activeMs = 1
    chat.state = .idle
    return chat
}

/// The live chat as its host lists it and as its stream tells it: the
/// record, and whether its last turn failed.
@MainActor
private final class Live {
    var record = liveChat()
    var failed = false

    /// Its state, as a stream would give it (`ChatController.sampleState`).
    var state: ChatState {
        var state = ChatState()
        state.chat = record
        state.lastSeq = record.lastSeq
        if failed {
            var turn = ChatTurn()
            var completed = PWTurnCompleted()
            completed.status = .failed
            turn.completed = completed
            state.entries = [ChatEntry(id: "turn-t1", turnID: "t1", tsMs: 2, body: .turn(turn))]
        }
        return state
    }
}

/// The live chat changes on its host, and the window draws again, as the
/// app draws at each message of a host.
@MainActor
private func change(_ fixture: FixtureDock, _ live: Live, _ body: (Live) -> Void) {
    body(live)
    var hosts = fixture.review.hosts()
    for index in hosts.indices where hosts[index].chip.id == Fixture.workHostID {
        hosts[index].work.chats.removeAll { $0.chatID == live.record.chatID }
        hosts[index].work.chats.append(live.record)
    }
    let fixed = hosts
    fixture.work.hosts = { fixed }
    fixture.chat.hosts = { fixed }
    fixture.review.hosts = { fixed }
    fixture.work.changed()
    fixture.root.layoutSubtreeIfNeeded()
}

@MainActor @Test func a925_theMarkOnAChatTabFollowsTheStateOfItsChatInEveryGroup() throws {
    let fixture = try FixtureDock.chat()
    let dock = fixture.view
    let tokens = fixture.style.tokens
    let live = Live()
    let samples = fixture.chat.sampleState
    fixture.chat.sampleState = { [live] chatID in chatID == live.record.chatID ? live.state : samples(chatID) }
    let liveTab = tab(live.record.chatID)
    change(fixture, live) { _ in }
    let chats = try #require(dock.model.group(holding: tab(tieRule))).id
    #expect(dock.model.group(holding: liveTab)?.id == chats, "the live chat has a tab with the others")

    /// The mark of the live chat's tab, the color at its middle, and
    /// whether an arc turns over that tab.
    func look() throws -> (mark: AgentDot?, color: NSColor?, arc: Bool) {
        let png = try Snapshotter.png(of: fixture.root, size: fixture.root.bounds.size)
        let color = try markRect(dock, liveTab, tokens: tokens).flatMap {
            Snapshotter.color(in: png, at: dock.convert(CGPoint(x: $0.midX, y: $0.midY), to: fixture.root))
        }
        let group = try #require(dock.model.group(holding: liveTab))
        let index = try #require(group.tabs.firstIndex(of: liveTab))
        let rect = try #require(dock.tabRects(of: group.id)[a925: index])
        return (dock.panel(liveTab)?.mark, color, spinners(dock).contains { $0.intersects(rect) })
    }
    let start = try look()
    #expect(start.mark == nil && start.color == nil && !start.arc, "idle: nothing, not \(String(describing: start.mark)) \(String(describing: start.color))")

    // Its agent works: the arc.
    change(fixture, live) { $0.record.state = .running }
    var now = try look()
    #expect(now.mark == .working && now.arc)
    // It waits for an answer: the apricot dot.
    change(fixture, live) {
        $0.record.state = .requiresAction
        $0.record.pendingApprovals = 1
    }
    now = try look()
    #expect(now.mark == .needsYou && near(now.color, Theme.Chat.approvalWarm) && !now.arc)
    // The turn ended with news the owner did not see: the white dot.
    change(fixture, live) {
        $0.record.state = .idle
        $0.record.pendingApprovals = 0
        $0.record.lastSeq = 3
    }
    now = try look()
    #expect(now.mark == .unread && near(now.color, tokens.text.color()))
    try Snapshotter.png(of: fixture.root, size: fixture.root.bounds.size).write(to: shotsDir.appendingPathComponent("a925-tab-unread.png"))

    // In a group of its own, at the right of the chats: the mark goes with the tab.
    dock.change { $0.move(liveTab, to: chats, edge: .right) }
    fixture.root.layoutSubtreeIfNeeded()
    #expect(dock.model.group(holding: liveTab)?.id != chats)
    change(fixture, live) {
        $0.record.state = .running
        $0.record.lastSeq = 4
    }
    now = try look()
    #expect(now.mark == .working && now.arc)
    let arc = try #require(try markRect(dock, liveTab, tokens: tokens))
    #expect(spinners(dock).contains { abs($0.minX - arc.minX) < 0.5 && abs($0.minY - arc.minY) < 0.5 })
    try Snapshotter.png(of: fixture.root, size: fixture.root.bounds.size).write(to: shotsDir.appendingPathComponent("a925-tab-working-own-group.png"))

    // Its last turn failed: the red dot.
    change(fixture, live) {
        $0.record.state = .idle
        $0.failed = true
    }
    now = try look()
    #expect(now.mark == .error && near(now.color, Theme.Color.del) && !now.arc)

    // Idle again, all seen: nothing, and no arc left behind.
    change(fixture, live) {
        $0.failed = false
        $0.record.lastSeq = 0
    }
    now = try look()
    #expect(now.mark == nil && now.color == nil && !now.arc)
}
