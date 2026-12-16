import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private final class A4518Home {
    let setup: A710Setup
    let controls: PhoneAgentControls
    let waiting: BNChat
    var visible = true
    var opened: [PhoneAgentDetails.Target] = []

    private init(_ setup: A710Setup, waiting: BNChat) {
        self.setup = setup
        self.waiting = waiting
        controls = PhoneAgentControls(setup.model)
    }

    static func make() async throws -> A4518Home {
        var snapshot = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make(), lastSeq: 2)
        snapshot.projects[0].kind = .git
        snapshot.projects[0].createdMs = 1
        snapshot.workspaces[0].createdMs = 2
        snapshot.agents = AgentSamples.agents.filter { $0.agentID == "claude" }
        var waiting = snapshot.chats[0]
        waiting.agent = "claude"
        waiting.createdMs = 3
        waiting.activeMs = 100
        waiting.state = .requiresAction
        waiting.pendingApprovals = 1
        var failed = waiting
        failed.chatID = BastionID.make()
        failed.state = .idle
        failed.pendingApprovals = 0
        failed.activeMs = 200
        failed.lastTurn = .with {
            $0.seq = 2
            $0.completedMs = 200
            $0.status = .failed
        }
        failed.failureSetAside = false
        snapshot.chats = [waiting, failed]
        let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
        await setup.host.set(snapshot: snapshot)
        setup.model.start()
        setup.model.setActive(true, chatID: nil)
        setup.notifier.sceneChanged(active: true)
        await phoneEventually("current paired host") { setup.model.agentSource(on: setup.record.id) != nil }
        return A4518Home(setup, waiting: waiting)
    }

    var home: PhoneHomeValues {
        let model = setup.model
        let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: .now)
        let needs = NeedsYouValues.of(hosts: model.hosts, facts: model.chatFacts, answers: NeedsYouAnswers().state, now: .now)
        return PhoneHomeValues.of(rows: rows, needsYou: needs, machines: [], hosts: model.hosts,
                                  attention: PhoneHomeNeedsChat.live(rows, model: model))
    }

    var disclosure: PhoneHomeFailedTurns {
        let snapshot = home
        let items = PhoneHomeFailedTurns.hidden(in: snapshot, details: controls.details(in: snapshot), model: setup.model)
        let route = PhoneAgentApproval.Route(notifier: setup.notifier) { [self] in visible }
        return PhoneHomeFailedTurns(items: items, home: snapshot, controls: controls, route: route, interacted: {}) {
            [self] in opened.append($0.target)
        }
    }

    func publish(_ chat: BNChat) async throws {
        try await setup.host.pushHostEvent(.with { $0.chatUpserted = chat })
        await phoneEventually("updated chat") { self.setup.model.hosts.first?.work.chats.contains(chat) == true }
    }
}

@MainActor @Test func a4518_onlyHiddenSiblingsAppearAndNeverIncreaseUrgentCounts() async throws {
    let fixture = try await A4518Home.make()
    defer { Task { await fixture.setup.end() } }
    let first = fixture.disclosure
    let item = try #require(first.items.first)
    let approval = try #require(first.home.attention.first)
    #expect(first.home.attention.count == 1 && approval.status == .approval(1))
    #expect(first.home.waiting?.asks[approval.ref]?.chatID == fixture.waiting.chatID)
    #expect(first.home.needsYou == 1 && first.home.waiting?.total == 1)
    #expect(first.items.count == 1 && item.failure.ref != approval.ref)
    #expect(item.agent.chat.title == approval.title)
    var duplicate = first.home
    duplicate.rows += first.home.rows
    let details = fixture.controls.details(in: duplicate)
    #expect(PhoneHomeFailedTurns.hidden(in: duplicate, details: details, model: fixture.setup.model).isEmpty)
    var other = item.failure.expected
    other.chatID = BastionID.make()
    other.activeMs += 1
    try await fixture.publish(other)
    #expect(fixture.disclosure.items.count == 2 && fixture.home.needsYou == 1)
    var resolved = fixture.waiting
    resolved.pendingApprovals = 0
    resolved.state = .idle
    try await fixture.publish(resolved)
    let remaining = fixture.disclosure
    #expect(remaining.home.needsYou == 0 && remaining.home.attention.map(\.chatID) == [other.chatID])
    #expect(remaining.items.map(\.id) == [item.id])
    var aside = item.failure.expected
    aside.failureSetAside = true
    try await fixture.publish(aside)
    #expect(fixture.disclosure.items.isEmpty)
}

@MainActor @Test func a4518_replacementRemovedChatAndConnectionInvalidateTheOriginalFailure() async throws {
    let fixture = try await A4518Home.make()
    let setup = fixture.setup
    defer { Task { await setup.end() } }
    let first = fixture.disclosure
    let old = try #require(first.items.first)
    func current(_ item: NeedsYouFailedTurns.Item, _ view: PhoneHomeFailedTurns) -> Bool {
        NeedsYouFailedTurns.canOpen(item, in: view.home, controls: view.controls, route: view.route)
    }
    #expect(current(old, first))
    var replacement = old.failure.expected
    replacement.lastSeq += 1
    replacement.activeMs += 1
    replacement.lastTurn.seq = replacement.lastSeq
    replacement.lastTurn.completedMs = replacement.activeMs
    try await fixture.publish(replacement)
    let fresh = fixture.disclosure
    let next = try #require(fresh.items.first)
    #expect(next.agent.target == old.agent.target && next.id != old.id)
    #expect(!current(old, first) && current(next, fresh))
    try await setup.host.pushHostEvent(.with { $0.chatRemoved.id = replacement.chatID })
    await phoneEventually("removed chat") { fixture.disclosure.items.isEmpty }
    #expect(!current(next, fresh))
    replacement.createdMs += 1
    try await fixture.publish(replacement)
    let revised = fixture.disclosure
    let recreated = try #require(revised.items.first)
    #expect(!current(next, fresh) && current(recreated, revised))
    setup.model.modelListsConnection[setup.record.id] = recreated.agent.target.generation + 1
    #expect(!current(recreated, revised))
    #expect(fixture.home.needsYou == 1 && fixture.opened.isEmpty)
}

#if os(macOS)
@MainActor @Test func a4518_disclosureRequiresTheCurrentVisitAndOpensOnlyAgentDetail() async throws {
    let fixture = try await A4518Home.make()
    defer { Task { await fixture.setup.end() } }
    let screen = fixture.disclosure
    let item = try #require(screen.items.first)
    let (window, root) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func button(_ suffix: String) -> A3012Node? { a3012Nodes(root).first { $0.id == "home.failedTurns." + suffix } }
    #expect(button("open") == nil)
    try #require(button("toggle")?.press() == true)
    await phoneEventually("expanded failures") { button("open") != nil }
    let retained = try #require(button("open"))
    fixture.visible = false
    _ = retained.press()
    fixture.visible = true
    try #require(button("toggle")?.press() == true)
    await phoneEventually("collapsed failures") { button("open") == nil }
    _ = retained.press()
    #expect(fixture.opened.isEmpty)
    try #require(button("toggle")?.press() == true)
    await phoneEventually("new failure visit") { button("open") != nil }
    try #require(button("open")?.press() == true)
    #expect(fixture.opened == [item.agent.target])
    #expect(fixture.setup.model.chat == nil && fixture.home.needsYou == 1)
    let actions = await fixture.setup.host.commands.filter {
        switch $0 {
        case .checkedChatAction, .retryChat, .interruptChat, .answerApproval, .readEvents, .sendPrompt: true
        default: false
        }
    }
    #expect(actions.isEmpty)
}
#endif
