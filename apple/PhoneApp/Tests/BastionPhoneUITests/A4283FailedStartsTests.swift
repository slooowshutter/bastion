import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a4283WithStart(
    _ check: @MainActor (A710Setup, PhoneHomeValues, NeedsYouValues, PhoneAgentControls, NeedsYouAnswers) async throws -> Void
) async throws {
    var state = phoneSnapshot(chatState: .exited, lastSeq: 1)
    state.projects[0].kind = .git
    state.workspaces[0].createdMs = 1
    state.agents = AgentSamples.agents
    state.chats[0].agent = "claude"
    state.chats[0].createdMs = 2
    state.chats[0].queued = 1
    let chat = state.chats[0]
    var reset = phoneSession(chat: chat.chatID, seq: chat.lastSeq)
    reset.chat = chat
    reset.queue = [.with { $0.promptID = "queued" }]
    let setup = try await A710Setup.make(session: reset, bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    await setup.host.set(snapshot: state)
    let model = setup.model
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Current record") { model.hosts.first?.work.chats.first == chat && model.hosts.first?.catchingUp == false }
    let answers = NeedsYouAnswers()
    answers.testVisit(true)
    let controls = PhoneAgentControls(model)
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: .now)
    let values = NeedsYouValues.of(hosts: model.hosts, facts: [:], answers: answers.state, now: .now)
    let home = PhoneHomeValues.of(rows: rows, needsYou: values, machines: [], hosts: model.hosts)
    let proposed = NeedsYouFailedStarts(home: home, controls: controls, answers: answers, available: { true },
                                                   inspect: { _ in Issue.record("Opened an exited chat") })
    let initial = try #require(proposed)
    #expect(initial.starts.isEmpty)
    model.watchChat(chat.chatID, on: setup.record.id)
    await phoneEventually("Current queue") { !model.chatCatchingUp && model.chat?.state.lastSeq == 1 }
    var event = BNAgentEvent()
    event.seq = 2
    event.notice.level = .error
    event.notice.action = "retry"
    event.notice.text = "Start failed"
    try await setup.host.pushSessionEvent(event, chat: chat.chatID)
    await phoneEventually("Checked start failure") { model.watchedRetry() != nil }
    model.unwatchChat()
    try await check(setup, home, values, controls, answers)
}

@MainActor @Test func a4283_startsAppearUnderDecideWithoutBecomingQuestionsOrChangingTheBadge() async throws {
    try await a4283WithStart { setup, home, values, controls, answers in
        let proposed = NeedsYouFailedStarts(home: home, controls: controls, answers: answers, available: { true },
                                                     inspect: { _ in Issue.record("Filtering opened an agent") })
        let source = try #require(proposed)
        let starts = source.starts
        let start = try #require(starts.first)
        let all = NeedsYouFilter().apply(to: values, failedStarts: starts)
        #expect(values.isEmpty && !all.isEmpty && all.visible.count == 0 && all.visible.asks.isEmpty)
        #expect(all.counts == [.all: 1, .decide: 1])
        let project = try #require(all.projects.first)
        #expect(project.id.recordID == setup.record.id && project.id.projectID == start.id.id.projectID)
        for kind in [NeedsYouFilter.Kind.test, .do] {
            let other = NeedsYouFilter(kind: kind).apply(to: values, failedStarts: starts)
            #expect(other.isEmpty && other.counts == all.counts)
        }
        let selected = NeedsYouFilter(kind: .decide, projectID: project.id)
        #expect(selected.apply(to: values, failedStarts: starts).failedStarts.map(\.id) == [start.id])
        #expect(selected.apply(to: values).isEmpty)
        let missing = NeedsYouProject.ID(recordID: setup.record.id, projectID: "different")
        #expect(NeedsYouFilter(projectID: missing).apply(to: values, failedStarts: starts).isEmpty)

        var both = values
        both.asks = [NeedsYouAsk(recordID: "other", workspaceID: start.id.id.workspaceID, chatID: start.id.id.chatID,
                                workspace: "Other", chat: "Question", line: "Waits for your answer", age: "now",
                                machine: start.agent.row.workspace.machine)]
        let mixed = NeedsYouFilter().apply(to: both, failedStarts: starts)
        #expect(mixed.visible.count == 1 && mixed.visible.asks == both.asks && mixed.visible.manyMachines)
        #expect(mixed.counts == [.all: 2, .decide: 2] && mixed.machines.count == 2)
        let onlyOther = NeedsYouFilter(recordID: "other").apply(to: both, failedStarts: starts)
        #expect(onlyOther.failedStarts.isEmpty && onlyOther.visible.asks == both.asks)
        let onlyStart = NeedsYouFilter(recordID: setup.record.id).apply(to: both, failedStarts: starts)
        #expect(onlyStart.visible.asks.isEmpty && onlyStart.failedStarts.map(\.id) == [start.id])
    }
}

@MainActor @Test func a4283_oldVisitCoverAndSourceReplacementInvalidateReview() async throws {
    try await a4283WithStart { setup, home, _, controls, answers in
        var opened: [PhoneAgentDetails.Target] = []
        var shown = true
        @MainActor func list(_ values: PhoneHomeValues) -> NeedsYouFailedStarts? {
            NeedsYouFailedStarts(home: values, controls: controls, answers: answers, available: { shown },
                                 inspect: { opened.append($0) })
        }
        let source = try #require(list(home))
        let start = try #require(source.starts.first)
        #expect(source.current(start))
        source.open(start.agent)
        #expect(opened == [start.id])
        shown = false
        #expect(list(home) == nil && source.starts.isEmpty && !source.current(start))
        source.open(start.agent)
        answers.testVisit(false)
        shown = true
        #expect(list(home) == nil)
        answers.testVisit(true)
        source.open(start.agent)
        #expect(!source.current(start))
        var wrong = home
        wrong.rows[0].recordID = "different"
        let unrelated = try #require(list(wrong))
        #expect(unrelated.starts.isEmpty && !unrelated.current(start))

        let fresh = try #require(list(home))
        #expect(fresh.current(start))
        let cancelled = Task { @MainActor in fresh.current(start) }
        cancelled.cancel()
        #expect(await cancelled.value == false)
        let ready = await controls.prepare(start.turn, item: start.item)
        let review = try #require(ready)
        setup.model.modelListsConnection[setup.record.id] = start.turn.generation + 1
        #expect(fresh.starts.isEmpty && !fresh.current(start))
        fresh.open(start.agent)
        #expect(opened == [start.id])
        #expect(await controls.perform(review, item: start.item) == false)
        let sends = await setup.host.commands.filter {
            switch $0 {
            case .checkedChatAction, .retryChat: true
            default: false
            }
        }
        #expect(sends.isEmpty)
    }
}

@MainActor @Test func a4283_checkedRetryBecomesBusyAndCannotBeSentTwice() async throws {
    try await a4283WithStart { setup, home, _, controls, answers in
        let proposed = NeedsYouFailedStarts(home: home, controls: controls, answers: answers, available: { true },
                                                     inspect: { _ in Issue.record("Opened an agent during retry") })
        let source = try #require(proposed)
        let start = try #require(source.starts.first)
        let ready = await controls.prepare(start.turn, item: start.item)
        let review = try #require(ready)
        #expect(source.current(start))
        #expect(await controls.perform(review, item: start.item))
        #expect(!source.current(start))
        #expect(await controls.perform(review, item: start.item) == false)
        let sends = await setup.host.commands.compactMap { command -> BNCheckedChatAction? in
            if case .checkedChatAction(let action) = command { return action }
            return nil
        }
        #expect(sends == [start.turn.request])
    }
}
