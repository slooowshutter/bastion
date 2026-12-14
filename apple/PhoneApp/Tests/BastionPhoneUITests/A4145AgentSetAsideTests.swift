import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private final class A4145Browser {
    let setup: A710Setup
    let controls: PhoneAgentControls
    var visible = true
    var selected = true

    private init(_ setup: A710Setup) {
        self.setup = setup
        controls = PhoneAgentControls(setup.model)
    }

    static func make(state: BNSessionState = .idle, mark: Bool? = false) async throws -> A4145Browser {
        let id = BastionID.make()
        var snapshot = phoneSnapshot(workspace: BastionID.make(), chat: id, chatState: state, lastSeq: 2)
        snapshot.projects[0].kind = .git
        snapshot.projects[0].organizationID = "studio"
        snapshot.projects[0].createdMs = 1
        snapshot.workspaces[0].createdMs = 2
        snapshot.agents = AgentSamples.agents.filter { $0.agentID == "claude" }
        snapshot.chats[0].agent = "claude"
        snapshot.chats[0].createdMs = 3
        snapshot.chats[0].activeMs = 200
        snapshot.chats[0].lastTurn = .with {
            $0.seq = 2
            $0.status = .failed
            $0.completedMs = 200
        }
        if let mark { snapshot.chats[0].failureSetAside = mark }
        var reset = phoneSession(chat: id, seq: 2)
        reset.chat = snapshot.chats[0]
        let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
        await setup.host.set(session: reset, for: id)
        await setup.host.set(snapshot: snapshot)
        setup.model.start()
        setup.model.setActive(true, chatID: nil)
        setup.notifier.sceneChanged(active: true)
        await phoneEventually("published failure") { setup.model.agentSource(on: setup.record.id) != nil }
        return A4145Browser(setup)
    }

    var home: PhoneHomeValues {
        let model = setup.model
        let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date())
        return PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [])
    }

    var route: PhoneAgentApproval.Route {
        .init(notifier: setup.notifier) { [self] in visible }
    }

    func inspection() throws -> (PhoneAgentDetails.Agent, PhoneToolAccess.Source) {
        let snapshot = home
        let details = controls.details(in: snapshot)
        let row = try #require(snapshot.rows.first)
        let agent = try #require(details.agents(row).first)
        let family = try #require(PhoneAgentFamily(agent.target, in: details))
        let access = controls.toolAccess(family.id, in: snapshot) { [self] in selected }
        return (agent, try #require(access))
    }

    func publish(_ chat: BNChat) async throws {
        try await setup.host.pushHostEvent(.with { $0.chatUpserted = chat })
        await phoneEventually("new host snapshot") { self.setup.model.hosts.first?.work.chats.first == chat }
    }

    func requests() async -> [BNCheckedChatAction] {
        await setup.host.commands.compactMap {
            if case .checkedChatAction(let command) = $0 { return command }
            return nil
        }
    }
}

@MainActor @Test func a4145_onlyMatchingHostMarkClearsTheFailureAndPreservesHistoryAndUnread() async throws {
    let browser = try await A4145Browser.make()
    let setup = browser.setup
    defer { Task { await setup.end() } }
    let model = setup.model
    let (agent, access) = try browser.inspection()
    let failure = try #require(agent.failure)
    let card = try #require(PhoneHomeNeedsChat.live(browser.home.rows, model: model).first)
    #expect(card.current(model))
    #expect(agent.chat.displayState == .failed && agent.chat.unread != nil)
    let first = Task { await browser.controls.setAside(failure, access: access, route: browser.route) }
    let second = await browser.controls.setAside(failure, access: access, route: browser.route)
    let sent = await first.value
    #expect(sent != second)
    #expect(browser.controls.status(failure) == "Waiting for the Mac to confirm.")
    #expect(await browser.controls.setAside(failure, access: access, route: browser.route) == false)
    #expect(card.current(model))
    #expect(browser.home.rows.first?.displayWorkspace.state == .failed)
    var expected = BNCheckedChatAction()
    expected.expected = failure.expected
    expected.setFailureAside = true
    #expect(await browser.requests() == [expected])

    var handled = failure.expected
    handled.failureSetAside = true
    try await browser.publish(handled)
    let fresh = browser.home
    let row = try #require(fresh.rows.first)
    let updated = try #require(browser.controls.details(in: fresh).current(agent.target))
    #expect(updated.failure == nil && updated.lastTurn == agent.lastTurn)
    #expect(updated.state == "Failure set aside")
    #expect(row.chats.first?.outcome == handled.lastTurn)
    #expect(row.chats.first?.displayState == .unread && row.chats.first?.unread == agent.chat.unread)
    #expect(row.displayWorkspace.detail == "Failure set aside")
    #expect(PhoneAgentsFilter(state: .failed).groups(rows: fresh.rows, projects: [], page: .agents).isEmpty)
    #expect(PhoneHomeNeedsChat.live(fresh.rows, model: model).isEmpty)
    #expect(!card.current(model))
    #expect(NeedsYouValues.of(hosts: model.hosts, facts: [:], answers: .init(), now: Date()).count == 0)
    let seen = [handled.chatID: PhoneChatFacts(seenSeq: handled.lastSeq, lastTurnFailed: true, approvalTool: "")]
    let list = PhoneRoot.workspacesValues(hosts: model.hosts, facts: seen, notificationsOff: false, now: Date())
    #expect(list.workspaces.first?.state == .idle)
    #expect(PhoneRoot.drawerRows(hosts: model.hosts, facts: seen, now: Date()).first?.displayWorkspace.state == .idle)
    #expect(model.chat == nil && model.chatFacts.isEmpty && setup.center.posted.isEmpty)
    #expect(await setup.host.subscribes.allSatisfy { !$0.hasPrefix("session:") })
    #expect(await setup.host.commands.allSatisfy {
        switch $0 {
        case .answerApproval, .retryChat, .sendPrompt, .readEvents: false
        default: true
        }
    })
}

@MainActor @Test func a4145_oldHostsNestedAndUnsettledTurnsCannotOfferTheAction() async throws {
    let browser = try await A4145Browser.make(mark: nil)
    let setup = browser.setup
    defer { Task { await setup.end() } }
    let (old, _) = try browser.inspection()
    #expect(old.failure == nil && old.chat.displayState == .failed)
    #expect(PhoneHomeNeedsChat.live(browser.home.rows, model: setup.model).first?.status == .failed)
    var chat = try #require(setup.model.hosts.first?.work.chats.first)
    chat.failureSetAside = false
    try await browser.publish(chat)
    let (agent, access) = try browser.inspection()
    let failure = try #require(agent.failure)
    let mutations: [(inout BNChat) -> Void] = [
        { $0.queued = 1 }, { $0.pendingApprovals = 1 }, { $0.state = .requiresAction },
        { $0.state = .limitWait }, { $0.state = .running }, { $0.parentChatID = BastionID.make() },
        { $0.state = .exited; $0.queued = 1 }, { $0.lastTurn.status = .interrupted },
    ]
    for mutate in mutations {
        var changed = chat
        mutate(&changed)
        try await browser.publish(changed)
        let current = browser.home
        let row = try #require(current.rows.first)
        #expect(row.chats.first?.failureSetAside == nil)
        #expect(browser.controls.details(in: current).agents(row).allSatisfy { $0.failure == nil })
        #expect(await browser.controls.setAside(failure, access: access, route: browser.route) == false)
    }
    #expect(await browser.requests().isEmpty)
    #expect(PhoneAgentSetAside.failure(ConnectionError.stopped).contains("unconfirmed"))
    let stale = CommandError(code: .failedPrecondition, message: "private details")
    #expect(!PhoneAgentSetAside.failure(stale).contains(stale.message))
}

@MainActor @Test func a4145_hiddenReplacedAndReconnectedVisitsRefuseTheOriginalButton() async throws {
    let browser = try await A4145Browser.make(state: .exited)
    let setup = browser.setup
    defer { Task { await setup.end() } }
    let (agent, access) = try browser.inspection()
    let failure = try #require(agent.failure)
    #expect(agent.target.exitedFailure == agent.lastTurn && agent.target.start == nil)
    #expect(browser.controls.canSetAside(failure, access: access, route: browser.route))
    browser.visible = false
    #expect(await browser.controls.setAside(failure, access: access, route: browser.route) == false)
    browser.visible = true
    browser.selected = false
    #expect(await browser.controls.setAside(failure, access: access, route: browser.route) == false)
    browser.selected = true
    await setup.host.dropAll()
    await phoneEventually("fresh connection generation") {
        guard let source = setup.model.agentSource(on: setup.record.id) else { return false }
        return source.2 != agent.target.generation
    }
    #expect(await browser.controls.setAside(failure, access: access, route: browser.route) == false)
    let (next, reconnected) = try browser.inspection()
    let current = try #require(next.failure)
    var replacement = current.expected
    replacement.createdMs += 1
    try await browser.publish(replacement)
    #expect(await browser.controls.setAside(current, access: reconnected, route: browser.route) == false)
    #expect(await browser.requests().isEmpty)
}

@MainActor @Test func a4145_aNewSessionFailureOutranksAnOlderMark() async throws {
    let browser = try await A4145Browser.make()
    let setup = browser.setup
    defer { Task { await setup.end() } }
    let (agent, access) = try browser.inspection()
    let failure = try #require(agent.failure)
    let id = agent.chat.id
    setup.model.watchChat(id, on: setup.record.id)
    await phoneEventually("current session") { setup.model.chat?.state.lastSeq == 2 && !setup.model.chatCatchingUp }
    var events = phoneTurn("new", from: 3, status: .failed)
    events[0].tsMs = 300
    events[1].tsMs = 400
    try await setup.host.pushSessionEvent(events[0], chat: id)
    await phoneEventually("new turn") { setup.model.chat?.state.lastSeq == 3 }
    #expect(await browser.controls.setAside(failure, access: access, route: browser.route) == false)
    try await setup.host.pushSessionEvent(events[1], chat: id)
    await phoneEventually("new failure") { setup.model.chat?.state.lastSeq == 4 }
    var late = failure.expected
    late.failureSetAside = true
    try await browser.publish(late)
    let (newer, _) = try browser.inspection()
    #expect(newer.lastTurn?.seq == 4 && newer.failure == nil)
    #expect(newer.chat.displayState == .failed && newer.chat.failureSetAside == nil)
    #expect(PhoneHomeNeedsChat.live(browser.home.rows, model: setup.model).first?.status == .failed)
    #expect(await browser.requests().isEmpty)
    late.lastTurn = try #require(newer.lastTurn)
    late.lastSeq = 4
    late.activeMs = 400
    late.failureSetAside = false
    try await browser.publish(late)
    let (current, _) = try browser.inspection()
    #expect(current.failure?.expected == late)
    #expect(await browser.controls.setAside(failure, access: access, route: browser.route) == false)
    #expect(await browser.requests().isEmpty)
}

@MainActor @Test func a4145_mismatchedDrawnOutcomeAndReplacementWorkspaceCannotSend() async throws {
    let browser = try await A4145Browser.make()
    let setup = browser.setup
    defer { Task { await setup.end() } }
    let (agent, access) = try browser.inspection()
    let failure = try #require(agent.failure)
    var stale = browser.home
    stale.rows[0].chats[0].outcome?.completedMs += 1
    #expect(browser.controls.details(in: stale).current(agent.target)?.failure == nil)
    var replacement = failure.workspace
    replacement.createdMs += 1
    try await setup.host.pushHostEvent(.with { $0.workspaceUpserted = replacement })
    await phoneEventually("workspace replaced") { setup.model.hosts.first?.work.workspaces.first == replacement }
    #expect(await browser.controls.setAside(failure, access: access, route: browser.route) == false)
    #expect(await browser.requests().isEmpty)
}

@MainActor @Test func a4145_onlyADefiniteRefusalBelongsToTheExactSubmittedRecord() async throws {
    let browser = try await A4145Browser.make()
    defer { Task { await browser.setup.end() } }
    let first = try browser.inspection().0
    let failure = try #require(first.failure)
    let refused = PhoneAgentControls.Acknowledgement(id: failure.id, message: "Changed", rejected: failure.expected)
    let uncertain = PhoneAgentControls.Acknowledgement(id: failure.id, message: "Not confirmed")
    #expect(refused.status(for: failure) == "Changed")
    var record = failure.expected
    record.lastSeq += 1
    try await browser.publish(record)
    let updated = try browser.inspection().0
    let fresh = try #require(updated.failure)
    #expect(fresh.id == failure.id)
    #expect(refused.status(for: fresh) == nil)
    #expect(uncertain.status(for: fresh) == "Not confirmed")
    #expect(await browser.requests().isEmpty)
}
