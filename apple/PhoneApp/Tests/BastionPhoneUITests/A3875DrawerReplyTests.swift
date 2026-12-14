import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3875_onlyTheExpandedOwnerCanInspectAnExactBackgroundCursor() async throws {
    let folder = try PhoneTempFolder().make()
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    let model = phoneModel(folder, host: host, keys: keys)
    defer { Task { await model.stop(); folder.remove() } }
    let foreground = BastionID.make()
    let workspace = BastionID.make()
    var snapshot = phoneSnapshot(workspace: workspace, chat: foreground, lastSeq: 1)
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
    background.parentChatID = foreground
    snapshot.chats.append(background)
    var pending = background
    pending.chatID = BastionID.make()
    pending.createdMs = 5
    pending.pendingApprovals = 1
    pending.state = .requiresAction
    snapshot.chats.append(pending)
    var reset = phoneSession(chat: foreground, seq: 1)
    reset.chat = snapshot.chats[0]
    await host.set(snapshot: snapshot)
    await host.set(session: reset, for: foreground)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("workspace published") { model.hosts.first?.work.chats.count == 3 }
    model.watchChat(foreground, on: record.id)
    await phoneEventually("foreground watch") { model.chat?.chatID == foreground && !model.chatCatchingUp }

    let controls = PhoneAgentControls(model)
    let place = PhoneDrawerPlace.workspace(recordID: record.id, workspaceID: workspace, chatID: foreground)
    let owners = PhoneDrawerGroups.live(model)
    let owner = try #require(owners.first)
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date())
    let row = try #require(rows.first)
    let values = PhoneDrawerValues(rows: rows, place: place, groupHosts: owners)
    let projects = PhoneRailProject.list(values, hosts: model.hosts)
    let panel = try #require(projects.first)
    func source(_ row: PhoneDrawerRow, project: PhoneRailProject? = nil) -> PhoneDrawerReply? {
        PhoneDrawerReply(row, owner: owner, place: place, project: project, model: model, controls: controls)
    }
    func requests() async -> [BNReadChatPreview] {
        await host.commands.compactMap {
            if case .readChatPreview(let target) = $0 { return target }
            return nil
        }
    }

    let watches = await host.subscribes
    let held = model.chat
    let facts = model.chatFacts
    let drawer = try #require(source(row))
    let target = try #require(drawer.targets[background.chatID])
    let scoped = try #require(source(row, project: panel))
    let inProject = try #require(scoped.targets[background.chatID])
    #expect(drawer.targets.count == 1 && scoped.targets.count == 1)
    #expect(target != inProject)
    var stale = row
    stale.workspace.branch += "-other"
    #expect(source(stale) == nil)
    stale = row
    stale.chats.append(contentsOf: row.chats)
    #expect(source(stale) == nil)
    #expect(await drawer.read(target) { false } == nil)
    #expect(await scoped.read(target) { true } == nil)
    #expect(await requests().isEmpty)

    let result = await scoped.read(inProject) { true }
    guard case .failure(let issue) = result else { Issue.record("The test host has no preview command"); return }
    #expect(!issue.message.contains(background.chatID) && !issue.message.contains(workspace))
    let expected = try #require(BNChatPreview.request(for: background))
    #expect(await requests() == [expected])
    background.lastSeq += 1
    try await host.pushHostEvent(.with { $0.chatUpserted = background })
    await phoneEventually("new sequence") { source(row) == nil }
    #expect(await drawer.read(target) { true } == nil)
    let updated = PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date())
    let after = try #require(updated.first)
    let next = try #require(source(after))
    let cursor = try #require(next.targets[background.chatID])
    #expect(cursor.chat.lastSeq == background.lastSeq)
    model.modelListsConnection[record.id, default: 0] += 1
    #expect(await next.read(cursor) { true } == nil)
    #expect(await requests() == [expected])
    #expect(await host.subscribes == watches)
    #expect(model.chat === held && model.chat?.chatID == foreground)
    #expect(model.chatFacts[background.chatID] == facts[background.chatID])
    let answers = await host.commands.compactMap { command -> BNAnswerApproval? in
        if case .answerApproval(let answer) = command { return answer }
        return nil
    }
    #expect(answers.isEmpty)
    #expect(model.hosts.first?.work.chats.first(where: { $0.chatID == pending.chatID })?.pendingApprovals == 1)
}
