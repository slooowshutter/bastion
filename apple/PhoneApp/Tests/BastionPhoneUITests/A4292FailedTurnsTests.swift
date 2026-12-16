import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private final class A4292List {
    let setup: A710Setup
    let controls: PhoneAgentControls
    let answers = NeedsYouAnswers()
    var visible = true
    var opened: [PhoneAgentDetails.Target] = []

    private init(_ setup: A710Setup) {
        self.setup = setup
        controls = PhoneAgentControls(setup.model)
        answers.testVisit(true)
    }

    static func make(state: BNSessionState = .idle) async throws -> A4292List {
        var snapshot = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make(), chatState: state, lastSeq: 2)
        snapshot.projects[0].kind = .git
        snapshot.projects[0].createdMs = 1
        snapshot.workspaces[0].createdMs = 2
        snapshot.agents = AgentSamples.agents.filter { $0.agentID == "claude" }
        snapshot.chats[0].agent = "claude"
        snapshot.chats[0].createdMs = 3
        snapshot.chats[0].activeMs = 200
        snapshot.chats[0].lastTurn = .with {
            $0.seq = 2
            $0.completedMs = 200
            $0.status = .failed
        }
        snapshot.chats[0].failureSetAside = false
        let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
        await setup.host.set(snapshot: snapshot)
        setup.model.start()
        setup.model.setActive(true, chatID: nil)
        setup.notifier.sceneChanged(active: true)
        await phoneEventually("published failure") { setup.model.agentSource(on: setup.record.id) != nil }
        return A4292List(setup)
    }

    var values: NeedsYouValues {
        NeedsYouValues.of(hosts: setup.model.hosts, facts: setup.model.chatFacts, answers: answers.state, now: .now)
    }

    var home: PhoneHomeValues {
        let model = setup.model
        let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: .now)
        return PhoneHomeValues.of(rows: rows, needsYou: values, machines: [], hosts: model.hosts)
    }

    func source(_ snapshot: PhoneHomeValues? = nil) throws -> NeedsYouFailedTurns {
        let route = PhoneAgentApproval.Route(notifier: setup.notifier) { [self] in visible }
        let source = NeedsYouFailedTurns(home: snapshot ?? home, controls: controls, answers: answers, route: route) {
            [self] in opened.append($0)
        }
        return try #require(source)
    }

    func publish(_ chat: BNChat) async throws {
        try await setup.host.pushHostEvent(.with { $0.chatUpserted = chat })
        await phoneEventually("new host snapshot") { self.setup.model.hosts.first?.work.chats.contains(chat) == true }
    }

    func checkNoCommands() async {
        let commands = await setup.host.commands.filter {
            switch $0 {
            case .checkedChatAction, .retryChat, .interruptChat: true
            default: false
            }
        }
        #expect(commands.isEmpty)
    }
}

@MainActor @Test func a4292_failedTurnsAreSeparateFromWaitingAndScopedToTheSelectedMacAndProject() async throws {
    let list = try await A4292List.make(state: .exited)
    defer { Task { await list.setup.end() } }
    let source = try list.source()
    let item = try #require(source.items.first)
    let values = list.values
    let matches = NeedsYouFilter().apply(to: values, failedTurns: source.items)
    #expect(!matches.isEmpty && matches.failedStarts.isEmpty && matches.visible.count == 0 && matches.visible.isEmpty)
    #expect(matches.counts == [.all: 1, .decide: 1])
    let project = try #require(matches.projects.first?.id)
    let selected = NeedsYouFilter(kind: .decide, recordID: list.setup.record.id, projectID: project)
    #expect(selected.apply(to: values, failedTurns: source.items).failedTurns.map(\.id) == [item.id])
    let other = NeedsYouProject.ID(recordID: list.setup.record.id, projectID: "different")
    for filter in [NeedsYouFilter(kind: .do), .init(kind: .test), .init(recordID: "other"), .init(projectID: other)] {
        #expect(filter.apply(to: values, failedTurns: source.items).isEmpty)
    }
    #expect(list.opened.isEmpty)
    source.open(item)
    #expect(list.opened == [item.agent.target])
    #expect(list.setup.model.chat == nil)
    await list.checkNoCommands()
}

@MainActor @Test func a4292_rejectsDuplicateTargetsCoversOldVisitsAndSupersededFailures() async throws {
    let list = try await A4292List.make()
    defer { Task { await list.setup.end() } }
    let source = try list.source()
    let item = try #require(source.items.first)
    var duplicate = list.home
    duplicate.rows.append(item.agent.row)
    let ambiguous = try list.source(duplicate)
    #expect(ambiguous.items.isEmpty)
    ambiguous.open(item)
    list.visible = false
    source.open(item)
    list.answers.testVisit(false)
    list.visible = true
    list.answers.testVisit(true)
    source.open(item)
    #expect(source.items.isEmpty)
    let fresh = try list.source()
    var changed = item.failure.expected
    changed.lastSeq += 1
    try await list.publish(changed)
    fresh.open(item)
    let newer = try list.source()
    let replacement = try #require(newer.items.first)
    #expect(replacement.id == item.id && replacement.failure.expected != item.failure.expected)
    newer.open(item)
    changed.failureSetAside = true
    try await list.publish(changed)
    newer.open(replacement)
    let handled = try list.source()
    #expect(handled.items.isEmpty && list.opened.isEmpty)
    await list.checkNoCommands()
}

@MainActor @Test func a4292_rejectsReplacedWorkspaceAndConnection() async throws {
    let list = try await A4292List.make()
    let setup = list.setup
    defer { Task { await setup.end() } }
    let source = try list.source()
    let item = try #require(source.items.first)
    var space = item.failure.workspace
    space.branch = "replacement"
    try await setup.host.pushHostEvent(.with { $0.workspaceUpserted = space })
    await phoneEventually("workspace changed") { setup.model.hosts.first?.work.workspaces.first == space }
    source.open(item)
    let next = try list.source()
    let current = try #require(next.items.first)
    setup.model.modelListsConnection[setup.record.id] = current.id.target.generation + 1
    next.open(current)
    #expect(list.opened.isEmpty)
    await list.checkNoCommands()
}

@MainActor @Test func a4292_aRetryableStartIsNotACompletedFailure() async throws {
    let list = try await A4292List.make()
    let setup = list.setup
    defer { Task { await setup.end() } }
    let initial = try list.source()
    let turn = try #require(initial.items.first)
    var chat = phoneSnapshot(workspace: turn.agent.id.workspaceID, chatState: .exited, lastSeq: 1).chats[0]
    chat.agent = "claude"
    chat.createdMs = 4
    chat.queued = 1
    var reset = phoneSession(chat: chat.chatID, seq: chat.lastSeq)
    reset.chat = chat
    reset.queue = [.with { $0.promptID = "queued" }]
    await setup.host.set(session: reset, for: chat.chatID)
    try await list.publish(chat)
    let model = setup.model
    model.watchChat(chat.chatID, on: setup.record.id)
    await phoneEventually("current queue") { !model.chatCatchingUp && model.chat?.state.lastSeq == 1 }
    var event = BNAgentEvent()
    event.seq = 2
    event.notice.level = .error
    event.notice.action = "retry"
    event.notice.text = "Start failed"
    try await setup.host.pushSessionEvent(event, chat: chat.chatID)
    await phoneEventually("verified retry") { model.watchedRetry() != nil }
    model.unwatchChat()
    let proposed = NeedsYouFailedStarts(home: list.home, controls: list.controls, answers: list.answers,
                                        available: { true }, inspect: { _ in Issue.record("Opened during filtering") })
    let starts = try #require(proposed?.starts)
    let current = try list.source()
    let mixed = NeedsYouFilter().apply(to: list.values, failedStarts: starts, failedTurns: current.items)
    #expect(mixed.failedStarts.map(\.id.id.chatID) == [chat.chatID])
    #expect(mixed.failedTurns.map(\.id) == [turn.id])
    #expect(mixed.counts == [.all: 2, .decide: 2] && mixed.visible.count == 0)
    #expect(list.opened.isEmpty)
    await list.checkNoCommands()
}
