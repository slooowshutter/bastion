import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@Test func a3662_preserveHostNotesDefaultAndManualChoiceWithoutCopyingAmbiguousNotes() {
    let rows = PhoneChoice.models(AgentSamples.claudeModels, current: "manual")
    #expect(rows.first?.note == "The model of your Claude settings")
    #expect(rows.first { $0.id == "sonnet" }?.note == "Everyday work")
    #expect(rows.last?.note == ModelChoices.notListed)
    var list = AgentSamples.models
    #expect(PhoneChoice.models(list, current: "").first?.note == "GPT-6-Astra")
    list.models[0].note = "Duplicate"
    list.models[1].note = "Multiple\nlines"
    list.models.append(list.models[0])
    let ambiguous = PhoneChoice.models(list, current: "")
    #expect(ambiguous.allSatisfy { $0.note.isEmpty })
    #expect(ambiguous.map(\.id) == ModelChoices.models(list, current: "").map(\.id))
}

@Test func a3662_newChatNotesStayOnTheExactRegisteredAgentAndModel() throws {
    var agent = try #require(AgentSamples.agents.first { $0.agentID == "claude" })
    agent.agentID = "studio"
    var second = agent
    second.agentID = "other"
    var firstList = AgentSamples.claudeModels
    firstList.models[1].id = "café"
    var secondList = firstList
    secondList.models[1].note = "Other model"
    let lists = ["studio": firstList, "other": secondList]
    let current = NewChatModel(agent: "studio", model: "café", name: "One", agentName: "Studio")
    var choices = PhoneChoices(currentAgent: "codex")
    choices.describe([agent, second], lists: lists)
    #expect(choices.note(for: current) == "For the hardest work")
    var changed = current
    changed.agent = "other"
    #expect(choices.note(for: changed) == "Other model")
    changed.model = "cafe\u{301}"
    #expect(choices.note(for: changed).isEmpty)
    choices.describe([agent, agent], lists: lists)
    #expect(choices.note(for: current).isEmpty)
    agent.modelProvider.models = [current.model]
    choices.describe([agent], lists: lists)
    #expect(choices.note(for: current).isEmpty)
}

@MainActor @Test func a3662_realChatAndFreshChoicesDoNotRetargetOrAffectApprovals() async throws {
    let temp = try PhoneTempFolder().make()
    let folder = try FixtureHost.folder(in: temp.url)
    let world = FixtureWorld()
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in FixtureDialer(world: world) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); temp.remove() } }
    await phoneEventually("ready") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    let id = FixtureHost.recordID
    let chat = "tab-rule"
    model.watchChat(chat, on: id)
    await phoneEventually("request") { model.chat?.state.approvals.isEmpty == false && !model.chatCatchingUp }
    let actions = PhoneRoot.chatActions(of: model, recordID: id, workspaceID: "ws-tie", back: {}, openTerminal: {})
    let offered = try await actions.choices(chat)
    let source = try #require(offered.source)
    #expect(actions.choicesCurrent(source))
    #expect(offered.currentAgentName == "Claude Code")
    #expect(offered.models.first { $0.id == "opus" }?.note == "Deep work")
    #expect(offered.efforts.allSatisfy { $0.note.isEmpty })
    let fresh = try #require(offered.newChatModels.first { $0.agent == "codex" && $0.model.isEmpty })
    #expect(offered.note(for: fresh) == "GPT-6-Astra")
    #expect(model.chat?.state.approvals.isEmpty == false)
    try await actions.startModelChat(fresh)
    #expect(!actions.choicesCurrent(source))
    let new = try #require(model.chat?.chatID)
    await phoneEventually("Codex chat") { model.chat?.state.chat.agent == "codex" && !model.chatCatchingUp }
    let next = try await actions.choices(new)
    let codex = try #require(next.source)
    #expect(next.currentAgentName == "Codex" && actions.choicesCurrent(codex))
    let claude = try #require(next.newChatModels.first { $0.agent == "claude" && $0.model == "opus" })
    #expect(next.note(for: claude) == "Deep work")
    #expect(await world.pendingApprovals(chat: chat).isEmpty == false)
    model.modelListsConnection[id, default: 0] += 1
    #expect(!actions.choicesCurrent(codex))
}
