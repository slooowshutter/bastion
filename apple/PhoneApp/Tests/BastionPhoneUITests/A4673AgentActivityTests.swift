import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

@MainActor @Observable private final class A4673Browser {
    let setup: A710Setup
    let controls: PhoneAgentControls
    var filter = PhoneAgentsFilter()
    var visible = true
    var covered = false
    var opened: [PhoneChatRef] = []

    private init(_ setup: A710Setup) {
        self.setup = setup
        controls = PhoneAgentControls(setup.model)
    }

    static func make() async throws -> A4673Browser {
        let setup = try await A710Setup.make(session: a710_session(), bundle: nil, inFront: true, start: false)
        var data = phoneSnapshot(workspace: BastionID.make(), chatState: .requiresAction, lastSeq: 1)
        data.projects[0].kind = .git
        data.projects[0].createdMs = 1
        data.workspaces[0].createdMs = 2
        data.agents = AgentSamples.agents.filter { $0.agentID == "claude" }
        data.chats[0].agent = "claude"
        data.chats[0].createdMs = 3
        data.chats[0].activeMs = UInt64(Date().timeIntervalSince1970 * 1000)
        data.chats[0].pendingApprovals = 1
        var child = data.chats[0]
        child.chatID = BastionID.make()
        child.parentChatID = data.chats[0].chatID
        child.title = "Review standings"
        child.state = .idle
        child.pendingApprovals = 0
        child.activeMs -= PhoneActivity.hourMs
        child.lastTurn = .with { $0.seq = 1; $0.completedMs = child.activeMs; $0.status = .failed }
        data.chats.append(child)
        await setup.host.set(snapshot: data)
        setup.model.start()
        setup.model.setActive(true, chatID: nil)
        setup.notifier.sceneChanged(active: true)
        await phoneEventually("Two current agents") {
            NeedsYouChiefReceipt.link(setup.record.id, in: setup.model) != nil && setup.model.hosts.first?.work.chats.count == 2
        }
        return A4673Browser(setup)
    }

    var screen: PhoneAgentActivity {
        let model = setup.model
        let now = Date()
        let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: now)
        let queue = NeedsYouValues.of(hosts: model.hosts, facts: model.chatFacts, answers: .init(), now: now)
        let home = PhoneHomeValues.of(rows: rows, needsYou: queue, machines: [],
                                      projects: PhoneRoot.dashboardProjects(model.hosts), hosts: model.hosts)
        let groups = filter.groups(rows: rows, projects: home.projects, page: .agents, organizations: home.organizations)
        let route = PhoneAgentApproval.Route(notifier: setup.notifier) { [self] in !covered }
        let scope = PhoneAgentInbox.Scope(filter)
        return PhoneAgentActivity(home: home, filter: filter, groups: groups, details: controls.details(in: home),
                                  controls: controls, route: route, visible: { [self] in visible && PhoneAgentInbox.Scope(filter) == scope },
                                  now: now, clocks: [:]) { [self] row, id in
            opened.append(PhoneChatRef(recordID: row.recordID, chatID: id))
            return true
        }
    }
}

@MainActor @Test func a4673_searchAndKeyboardStateNarrowTheSamePreFoldActivity() async throws {
    let browser = try await A4673Browser.make()
    defer { Task { await browser.setup.end() } }
    let first = browser.screen
    let root = try #require(first.groups.first?.agents.first)
    browser.filter.toggle(root.id)
    let folded = browser.screen
    #expect(folded.groups.first?.agents.count == 1)
    let full = try #require(folded.selection)
    let report = PhoneActivity(home: full.home, now: folded.now)
    #expect(report.count == 2 && report.waiting == 1 && report.failed == 1)
    let child = try #require(report.hours[1].updates.first)
    let rawChild = try #require(first.home.rows.first?.chats.first(where: { $0.id == child.chat.id }))
    #expect(child.chat == rawChild && child.chat.displayState == .failed)
    let failed = try #require(PhoneAgentStateBar.states.firstIndex(of: .failed))
    let index = try #require(PhoneAgentStateBar.neighbor(of: failed - 1, key: .rightArrow, modifiers: [], rtl: false))
    browser.filter.state = PhoneAgentStateBar.states[index]
    browser.filter.query = "standings"
    let narrowed = try #require(browser.screen.selection)
    #expect(narrowed.members.count == 1 && narrowed.home.rows.first?.chats == [rawChild])
    #expect(!folded.follow(child.row, chatID: child.chat.id, in: full))
    browser.filter.query = "No match"
    #expect(browser.screen.selection?.members.isEmpty == true && browser.opened.isEmpty)
}

@MainActor @Test func a4673_onlyTheSamePublishedChatMayOpenAndNeverFromAnOldVisit() async throws {
    let browser = try await A4673Browser.make()
    defer { Task { await browser.setup.end() } }
    let screen = browser.screen
    let shown = try #require(screen.selection)
    let row = try #require(shown.home.rows.first)
    let chat = try #require(row.chats.first)
    browser.covered = true
    #expect(!screen.follow(row, chatID: chat.id, in: shown))
    browser.covered = false
    browser.visible = false
    #expect(!screen.follow(row, chatID: chat.id, in: shown))
    browser.visible = true
    #expect(screen.follow(row, chatID: chat.id, in: shown))
    let setup = browser.setup
    var next = try #require(setup.model.hosts.first?.work.chats.first(where: { $0.chatID == chat.id }))
    next.lastSeq += 1
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = next })
    await phoneEventually("New sequence") { setup.model.hosts.first?.work.chats.contains(next) == true }
    #expect(!screen.follow(row, chatID: chat.id, in: shown))
    let refreshed = browser.screen
    let current = try #require(refreshed.selection)
    #expect(refreshed.current(current) != nil)
    setup.model.modelListsConnection[row.recordID, default: 0] += 1
    #expect(refreshed.current(current) == nil)
    #expect(browser.opened == [PhoneChatRef(recordID: row.recordID, chatID: chat.id)])
}

@MainActor @Test func a4673_offlineHistoryKeepsTheWarningAndAmbiguousOrReplacedRowsAreRejected() throws {
    let at = Date()
    let chat = PhoneDrawerChat(id: "same", title: "Check", state: .needsYou, age: "",
                               activeMs: UInt64(at.timeIntervalSince1970 * 1000), createdMs: 1, replySequence: 5)
    var row = PhoneDrawerRow(recordID: "first", workspace: PhoneSample.chatWorkspace, projectID: "app", chats: [chat])
    row.workspace.created = 1
    var other = row
    other.recordID = "second"
    let home = PhoneHomeValues.of(rows: [row, other], needsYou: 0, machines: [
        .init(recordID: row.recordID, machine: .home, address: "", link: .connecting)
    ])
    let groups = PhoneAgentsFilter().groups(rows: home.rows, projects: [], page: .agents)
    func select(_ value: PhoneHomeValues) -> PhoneAgentActivity.Selection? {
        PhoneAgentActivity.Selection(home: value, groups: groups, details: PhoneAgentDetails())
    }
    let matching = try #require(select(home))
    let report = PhoneActivity(home: matching.home, now: at)
    #expect(report.stale && report.count == 2 && report.waiting == 0)
    var duplicate = home
    duplicate.rows.append(row)
    #expect(select(duplicate) == nil)
    var changed = home
    changed.rows[0].chats[0].replySequence += 1
    #expect(select(changed) == nil)
    changed = home
    changed.rows[0].workspace.created += 1
    #expect(select(changed) == nil)
}

#if os(macOS)
@MainActor @Test func a4673_narrowDisclosureUsesTheRealActivityCardAndRetiresWhenHidden() async throws {
    let browser = try await A4673Browser.make()
    defer { Task { await browser.setup.end() } }
    let screen = browser.screen.frame(width: 306).environment(\.layoutDirection, .rightToLeft)
    let (window, root) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: .large)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == id }
    }
    let before = await browser.setup.host.subscribes.filter { $0.hasPrefix("session:") }
    #expect(node("agents.activity.report.hours") == nil)
    try #require(node("agents.activity")?.press() == true)
    await phoneEventually("Scoped hourly activity") { node("agents.activity.report.hours") != nil }
    #expect(node("agents.activity.report.states") != nil)
    browser.visible = false
    await phoneEventually("Hidden details") { node("agents.activity.report.hours") == nil }
    browser.visible = true
    #expect(node("agents.activity.report.chats") == nil && browser.opened.isEmpty && !window.isVisible)
    let after = await browser.setup.host.subscribes.filter { $0.hasPrefix("session:") }
    #expect(after == before)
}
#endif
