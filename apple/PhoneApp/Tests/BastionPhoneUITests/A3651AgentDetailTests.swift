import SwiftUI
import Testing
#if os(macOS)
import AppKit
#endif
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3651Setup(_ state: BNSessionState) async throws -> A710Setup {
    var snapshot = phoneSnapshot(chatState: state, lastSeq: 1)
    snapshot.projects[0].kind = .git
    snapshot.projects[0].organizationID = "studio"
    snapshot.workspaces[0].createdMs = 1
    snapshot.agents = AgentSamples.agents.filter { $0.agentID == "claude" }
    snapshot.chats[0].createdMs = 2
    snapshot.chats[0].agent = "claude"
    snapshot.chats[0].model = "claude-opus-5-5"
    snapshot.chats[0].queued = 1
    var reset = phoneSession(seq: 1)
    reset.chat = snapshot.chats[0]
    var prompt = BNQueuedPrompt()
    prompt.promptID = "first"
    reset.queue = [prompt]
    let setup = try await A710Setup.make(session: reset, bundle: nil, inFront: true, start: false)
    await setup.host.set(snapshot: snapshot)
    setup.model.start()
    setup.model.setActive(true, chatID: nil)
    setup.notifier.sceneChanged(active: true)
    await phoneEventually("current Mac") { setup.model.hosts.first?.state == .ready && setup.model.hosts.first?.catchingUp == false }
    return setup
}

@MainActor private func a3651Home(_ model: PhoneModel) -> PhoneHomeValues {
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date())
    return PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [])
}

@MainActor @Test func a3651_inspectWithoutOpeningOrStoppingAndInvalidateOnHostChanges() async throws {
    let setup = try await a3651Setup(.running)
    defer { Task { await setup.end() } }
    let model = setup.model
    let controls = PhoneAgentControls(model)
    let home = a3651Home(model)
    let row = try #require(home.rows.first)
    let agent = try #require(controls.details(in: home).agents(row).first)
    #expect(agent.state == "Running")
    #expect(agent.pending == "0 pending approvals · 1 queued message")
    #expect(controls.modelLabel(agent) == "Opus 5.5")
    let action = try #require(controls.action(agent))
    #expect(!action.turn.request.interrupt.cancelQueued)
    #if os(macOS)
    var choice: PhoneAgentDetails.Target?
    let view = PhoneAgentDetailButton(agents: [agent], id: "agent.here", context: agent.chat.title, title: "Agent details") {
        choice = $0.target
    }
    let (window, root) = PhoneSnapshot.laidOutView(of: view.frame(width: 284), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let button = try #require(a3012Nodes(root).first { $0.id == "inspect.agent.here" })
    #expect(button.object.accessibilityLabel?()?.contains(agent.chat.title) == true)
    #expect(button.press())
    #expect(choice == agent.target)
    #endif
    let prepared = await controls.prepare(action.turn, item: action.item)
    let confirmation = try #require(prepared)
    var update = BNHostEvent()
    update.chatUpserted = action.turn.expected
    update.chatUpserted.state = .requiresAction
    update.chatUpserted.pendingApprovals = 1
    try await setup.host.pushHostEvent(update)
    await phoneEventually("approval") { model.hosts.first?.work.chats.first == update.chatUpserted }
    let waiting = try #require(controls.details(in: a3651Home(model)).current(agent.target))
    #expect(waiting.state == "Needs you" && waiting.pending == "1 pending approval · 1 queued message")
    #expect(controls.action(waiting) == nil && controls.action(agent) == nil)
    #expect(!(await controls.perform(confirmation, item: action.item)))
    #expect(model.chat == nil)
    #expect(await setup.host.commands.allSatisfy {
        if case .checkedChatAction = $0 { return false }
        return true
    })
    var offline = try #require(model.hosts.first)
    offline.state = .disconnected
    let stale = PhoneAgentDetails(home: home, hosts: [offline], sources: PhoneDrawerGroups.live(model),
                                  generations: model.modelListsConnection)
    #expect(stale.current(agent.target) == nil)
}

@MainActor @Test func a3651_retryDetailRequiresThisPromptNoticeAndGenerationAndOneConfirmation() async throws {
    let setup = try await a3651Setup(.exited)
    defer { Task { await setup.end() } }
    let model = setup.model
    let controls = PhoneAgentControls(model)
    let home = a3651Home(model)
    let row = try #require(home.rows.first)
    func failure(_ sequence: UInt64) -> BNAgentEvent {
        var event = BNAgentEvent()
        event.seq = sequence
        event.notice.level = .error
        event.notice.action = "retry"
        event.notice.text = "Start failed"
        return event
    }
    func requests() async -> [BNCheckedChatAction] {
        await setup.host.commands.compactMap {
            if case .checkedChatAction(let command) = $0 { return command }
            return nil
        }
    }
    #expect(controls.details(in: home).agents(row).isEmpty)
    model.watchChat("chat-1", on: setup.record.id)
    await phoneEventually("opened") { model.chat?.state.lastSeq == 1 && !model.chatCatchingUp }
    #expect(controls.details(in: home).agents(row).isEmpty)
    try await setup.host.pushSessionEvent(failure(2), chat: "chat-1")
    await phoneEventually("first notice") { model.chat?.state.lastSeq == 2 }
    let failed = try #require(controls.details(in: home).agents(row).first)
    #expect(failed.state == "Couldn’t start" && !failed.isWorking)
    let retry = try #require(controls.action(failed))
    let prepared = await controls.prepare(retry.turn, item: retry.item)
    let confirmation = try #require(prepared)
    var changed = try #require(model.chat?.state)
    changed.queue[0].id = "replacement"
    let original = try #require(retry.turn.retry)
    let swapped = try #require(PhoneAgentRetry(changed, record: original.published, source: original.source, generation: original.generation))
    let replaced = PhoneAgentDetails(home: home, hosts: model.hosts, sources: PhoneDrawerGroups.live(model),
                                     generations: model.modelListsConnection, retries: [retry.turn.ref: swapped])
    #expect(replaced.current(failed.target) == nil)
    let other = try #require(replaced.agents(row).first)
    #expect(controls.action(other) == nil)
    try await setup.host.pushSessionEvent(failure(3), chat: "chat-1")
    await phoneEventually("new notice") { model.chat?.state.lastSeq == 3 }
    model.unwatchChat()
    #expect(controls.details(in: home).current(failed.target) == nil)
    #expect(controls.action(failed) == nil)
    #expect(!(await controls.perform(confirmation, item: retry.item)))
    let latest = try #require(controls.details(in: home).agents(row).first)
    let current = try #require(controls.action(latest))
    let fresh = await controls.prepare(current.turn, item: current.item)
    let confirmed = try #require(fresh)
    #expect(await requests().isEmpty)
    #expect(await controls.perform(confirmed, item: current.item))
    #expect(!(await controls.perform(confirmed, item: current.item)))
    var command = BNCheckedChatAction()
    command.expected = original.published
    command.expected.lastSeq = 3
    command.retry.chatID = "chat-1"
    #expect(await requests() == [command])
    model.modelListsConnection[setup.record.id, default: 0] += 1
    #expect(controls.details(in: home).current(latest.target) == nil)
    #expect(controls.action(latest) == nil)
}
