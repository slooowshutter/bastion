import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private final class A3872Visit {
    var selected = true

    func leave() -> String {
        selected = false
        return "Reply from a previous visit"
    }
}

@MainActor @Test func a3872_onlyTheVisibleBackgroundAgentCanReadAndKeepAReply() async throws {
    // A notifier starts its own watch when a new approval arrives. Isolate
    // the subscriptions made by this screen on the same real connection.
    let folder = try PhoneTempFolder().make()
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    let model = phoneModel(folder, host: host, keys: keys)
    defer { Task { await model.stop(); folder.remove() } }
    let workspace = BastionID.make()
    let foreground = BastionID.make()
    var snapshot = phoneSnapshot(workspace: workspace, chat: foreground)
    snapshot.projects[0].kind = .git
    snapshot.projects[0].organizationID = BastionID.make()
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].createdMs = 2
    snapshot.agents = AgentSamples.agents.filter { $0.agentID == "claude" }
    snapshot.chats[0].agent = "claude"
    snapshot.chats[0].createdMs = 3
    var background = snapshot.chats[0]
    background.chatID = BastionID.make()
    background.createdMs = 4
    background.lastSeq = 9
    snapshot.chats.append(background)
    var reset = phoneSession(chat: foreground)
    reset.chat = snapshot.chats[0]
    await host.set(snapshot: snapshot)
    await host.set(session: reset, for: foreground)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("published chats") { model.hosts.first?.work.chats.count == 2 }
    model.watchChat(foreground, on: record.id)
    await phoneEventually("one foreground session") { model.chat?.chatID == foreground && !model.chatCatchingUp }
    let held = model.chat
    let watches = await host.subscribes
    let facts = model.chatFacts
    let controls = PhoneAgentControls(model)
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: facts, now: Date())
    let home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [])
    let details = controls.details(in: home)
    let row = try #require(rows.first)
    let agents = details.agents(row)
    let visit = A3872Visit()
    func history(_ id: String) throws -> PhoneAgentTurnsSource {
        let agent = try #require(agents.first(where: { $0.chat.id == id }))
        let family = try #require(PhoneAgentFamily(agent.target, in: details))
        let access = try #require(controls.toolAccess(family.id, in: home) { visit.selected })
        return try #require(controls.recordedTurns(access))
    }
    func requests() async -> [BNReadChatPreview] {
        await host.commands.compactMap {
            if case .readChatPreview(let target) = $0 { return target }
            return nil
        }
    }

    let watched = try history(foreground)
    #expect(watched.recentTarget() == nil)
    let source = try history(background.chatID)
    let target = try #require(source.recentTarget())
    #expect(target.offersReply)
    #expect(await source.recordedReply(target) { false } == nil)
    #expect(await requests().isEmpty)

    let result = await source.recordedReply(target) { true }
    guard case .failure(let failure) = result else { Issue.record("Expected an unavailable command"); return }
    #expect(!failure.message.isEmpty)
    let expected = try #require(BNChatPreview.request(for: background))
    #expect(await requests() == [expected])
    #expect(await host.subscribes == watches)

    var delayed = source
    delayed.replyQuery = { _ in nil }
    #expect(await delayed.recordedReply(target) { true } == .success(nil))
    delayed.replyQuery = { _ in await visit.leave() }
    #expect(await delayed.recordedReply(target) { true } == nil)
    #expect(!visit.selected && source.recentTarget() == nil)
    visit.selected = true

    background.lastSeq += 1
    try await host.pushHostEvent(.with { $0.chatUpserted = background })
    await phoneEventually("cursor advanced") { source.recentTarget()?.chat.lastSeq == background.lastSeq }
    #expect(await source.recordedReply(target) { true } == nil)
    let advanced = try #require(source.recentTarget())
    background.pendingApprovals = 1
    background.state = .requiresAction
    try await host.pushHostEvent(.with { $0.chatUpserted = background })
    await phoneEventually("approval published") { source.recentTarget()?.chat.pendingApprovals == 1 }
    let pending = try #require(source.recentTarget())
    #expect(!pending.offersReply)
    #expect(await source.recordedReply(advanced) { true } == nil)
    #expect(await source.recordedReply(pending) { true } == nil)
    #expect(await requests() == [expected])
    #expect(await host.subscribes == watches)
    let answers = await host.commands.compactMap { command -> BNAnswerApproval? in
        if case .answerApproval(let answer) = command { return answer }
        return nil
    }
    #expect(answers.isEmpty)
    #expect(model.chat === held && model.chat?.chatID == foreground)
    #expect(model.chatFacts[background.chatID] == facts[background.chatID])
    model.modelListsConnection[record.id, default: 0] += 1
    #expect(source.recentTarget() == nil)
}
