import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

@MainActor private final class A4624Browser {
    let setup: A710Setup
    let controls: PhoneAgentControls
    var filter = PhoneAgentsFilter()
    var visible = true
    var covered = false
    var inspected: [PhoneAgentDetails.Target] = []

    private init(_ setup: A710Setup) {
        self.setup = setup
        controls = PhoneAgentControls(setup.model)
    }

    static func make() async throws -> A4624Browser {
        let setup = try await A710Setup.make(session: a710_session(), bundle: nil, inFront: true, start: false)
        var snapshot = phoneSnapshot(workspace: BastionID.make(), chatState: .requiresAction, lastSeq: 1)
        snapshot.projects[0].kind = .git
        snapshot.projects[0].createdMs = 1
        snapshot.workspaces[0].createdMs = 2
        snapshot.agents = AgentSamples.agents.filter { $0.agentID == "claude" }
        snapshot.chats[0].agent = "claude"
        snapshot.chats[0].createdMs = 3
        snapshot.chats[0].activeMs = 400
        snapshot.chats[0].pendingApprovals = 1
        var child = snapshot.chats[0]
        child.chatID = BastionID.make()
        child.parentChatID = snapshot.chats[0].chatID
        child.title = "Compare changes"
        child.activeMs = 300
        child.pendingApprovals = 0
        child.state = .idle
        child.lastTurn = .with {
            $0.seq = 1
            $0.completedMs = 200
            $0.status = .failed
        }
        snapshot.chats.append(child)
        var failed = child
        failed.chatID = BastionID.make()
        failed.title = "Fix warnings"
        failed.activeMs = 200
        failed.parentChatID = ""
        failed.failureSetAside = false
        snapshot.chats.append(failed)
        await setup.host.set(snapshot: snapshot)
        setup.model.start()
        setup.model.setActive(true, chatID: nil)
        setup.notifier.sceneChanged(active: true)
        await phoneEventually("Agents source") {
            NeedsYouChiefReceipt.link(setup.record.id, in: setup.model) != nil
        }
        return A4624Browser(setup)
    }

    var home: PhoneHomeValues {
        let model = setup.model
        let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: .now)
        let waiting = NeedsYouValues.of(hosts: model.hosts, facts: model.chatFacts, answers: .init(), now: .now)
        return PhoneHomeValues.of(rows: rows, needsYou: waiting, machines: [],
                                  projects: PhoneRoot.dashboardProjects(model.hosts), hosts: model.hosts)
    }

    func inbox(_ supplied: PhoneHomeValues? = nil) -> PhoneAgentInbox {
        let home = supplied ?? self.home
        let details = controls.details(in: home)
        let groups = filter.groups(rows: home.rows, projects: home.projects, page: .agents, organizations: home.organizations)
        let route = PhoneAgentApproval.Route(notifier: setup.notifier) { [self] in !covered }
        let scope = PhoneAgentInbox.Scope(filter)
        return PhoneAgentInbox(home: home, groups: groups, details: details, controls: controls, route: route,
                               visible: { [self] in visible && PhoneAgentInbox.Scope(filter) == scope },
                               inspect: { [self] in inspected.append($0.target) })
    }

    func publish(_ chat: BNChat) async throws {
        try await setup.host.pushHostEvent(.with { $0.chatUpserted = chat })
        await phoneEventually("New chat state") { self.setup.model.hosts.first?.work.chats.contains(chat) == true }
    }

    func unchanged() async {
        let sends = await setup.host.commands.filter {
            switch $0 {
            case .checkedChatAction, .retryChat, .interruptChat, .answerApproval: true
            default: false
            }
        }
        #expect(sends.isEmpty)
        #expect(setup.model.chat == nil)
    }
}

@MainActor @Test func a4624_inboxUsesFilteredChatsBeforeFoldingAndExcludesHandledAndAmbiguousRows() async throws {
    let browser = try await A4624Browser.make()
    defer { Task { await browser.setup.end() } }
    let first = browser.inbox()
    let lead = try #require(first.items.first { $0.agent.approvals == 1 })
    let child = try #require(first.items.first { $0.id.parent != nil })
    let failed = try #require(first.items.first { $0.agent.failure != nil })
    browser.filter.toggle(lead.agent.id)
    let folded = browser.inbox()
    #expect(!folded.groups.flatMap(\.agents).contains { $0.id == child.agent.id })
    #expect(Set(folded.items.map(\.id)) == [lead.id, child.id, failed.id])
    #expect(folded.current(child)?.target == child.id)
    browser.filter.query = "compare"
    #expect(browser.inbox().items.map(\.id) == [child.id])
    #expect(folded.current(child) == nil)
    browser.filter.state = .needsYou
    #expect(browser.inbox().items.isEmpty)
    browser.filter.query = ""
    #expect(browser.inbox().items.map(\.id) == [lead.id])
    browser.filter.state = .failed
    #expect(Set(browser.inbox().items.map(\.id)) == [child.id, failed.id])
    var duplicate = browser.home
    duplicate.rows += duplicate.rows
    #expect(browser.inbox(duplicate).items.isEmpty)
    var handled = failed.reading.chat
    handled.failureSetAside = true
    try await browser.publish(handled)
    #expect(browser.inbox().items.map(\.id) == [child.id])
    await browser.unchanged()
}

@MainActor @Test func a4624_inspectionRequiresTheSameVisitPairingAndExactChat() async throws {
    let browser = try await A4624Browser.make()
    defer { Task { await browser.setup.end() } }
    let inbox = browser.inbox()
    let item = try #require(inbox.items.first { $0.agent.approvals == 1 })
    #expect(inbox.current(item)?.target == item.id)
    browser.covered = true
    #expect(inbox.current(item) == nil)
    browser.covered = false
    browser.visible = false
    #expect(inbox.current(item) == nil)
    browser.visible = true
    var changed = item.reading.chat
    changed.lastSeq += 1
    try await browser.publish(changed)
    #expect(inbox.current(item) == nil)
    let next = browser.inbox()
    let current = try #require(next.items.first { $0.id == item.id })
    #expect(next.current(current) != nil)
    browser.setup.model.modelListsConnection[browser.setup.record.id] = item.id.generation + 1
    #expect(next.current(current) == nil)
    #expect(next.items.isEmpty)
    #expect(browser.inspected.isEmpty)
    await browser.unchanged()
}

#if os(macOS)
@MainActor @Test func a4624_mountedReviewDoesNotReadOrSendAndOnlyCurrentDetailsOpen() async throws {
    let browser = try await A4624Browser.make()
    defer { Task { await browser.setup.end() } }
    let inbox = browser.inbox()
    let lead = try #require(inbox.items.first { $0.agent.approvals == 1 })
    let child = try #require(inbox.items.first { $0.id.parent != nil })
    let failed = try #require(inbox.items.first { $0.agent.failure != nil })
    let screen = inbox.frame(width: 304).environment(\.layoutDirection, .rightToLeft)
    let (window, view) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: .large)
    defer { window.orderOut(nil) }
    @MainActor func node(_ id: String) -> A3012Node? {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).first { $0.id == id }
    }
    @MainActor func row(_ item: PhoneAgentInbox.Item) -> A3012Node? {
        node("agents.inbox.row." + item.agent.row.id + "." + item.agent.chat.id)
    }
    let subscriptions = await browser.setup.host.subscribes.filter { $0.hasPrefix("session:") }
    #expect(row(lead) == nil)
    try #require(node("agents.inbox")?.press() == true)
    await phoneEventually("Waiting row") { row(lead) != nil }
    #expect(node("inspect.approval") == nil)
    try #require(row(lead)?.press() == true)
    await phoneEventually("Explicit review") { node("inspect.approval") != nil }
    try #require(row(failed)?.press() == true)
    await phoneEventually("Recorded failure") { node("inspect.setAside") != nil && node("inspect.approval") == nil }
    try #require(row(child)?.press() == true)
    await phoneEventually("Child can be inspected") { node("inspect.setAside") == nil && node("agents.inbox.inspect") != nil }
    browser.covered = true
    try #require(node("agents.inbox.inspect")?.press() == true)
    #expect(browser.inspected.isEmpty)
    browser.covered = false
    try #require(node("agents.inbox.inspect")?.press() == true)
    #expect(browser.inspected == [child.id])
    let after = await browser.setup.host.subscribes.filter { $0.hasPrefix("session:") }
    #expect(after == subscriptions)
    await browser.unchanged()
}
#endif
