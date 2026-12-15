import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3881_drawerChoosesTheStatusChatEvenWhenTheHelperHasTheSameTimestamp() async throws {
    let folder = try PhoneTempFolder().make()
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    let model = phoneModel(folder, host: host, keys: keys)
    defer { Task { await model.stop(); folder.remove() } }
    let workspace = BastionID.make()
    let ids = [BastionID.make(), BastionID.make()].sorted()
    var snapshot = phoneSnapshot(workspace: workspace, chat: ids[0], lastSeq: 1)
    snapshot.projects[0].kind = .git
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].createdMs = 2
    snapshot.chats[0].createdMs = 3
    snapshot.chats[0].activeMs = 7
    snapshot.chats[0].parentChatID = ids[1]
    var lead = snapshot.chats[0]
    lead.chatID = ids[1]
    lead.parentChatID = ""
    lead.createdMs = 4
    lead.title = "Review"
    lead.pendingApprovals = 1
    lead.state = .requiresAction
    snapshot.chats.append(lead)
    var reset = phoneSession(chat: ids[0], seq: 1)
    reset.chat = snapshot.chats[0]
    await host.set(snapshot: snapshot)
    await host.set(session: reset, for: ids[0])
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Both chats") { model.hosts.first?.work.chats.count == 2 }
    let owner = try #require(PhoneDrawerGroups.live(model).first)
    func current() throws -> PhoneDrawerRow {
        try #require(PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date()).first)
    }
    let row = try current()
    #expect(row.workspace.state == .needsYou)
    #expect(row.chatForStatus(on: owner, in: model) == lead.chatID)
    #expect(model.chat == nil)
    model.watchChat(ids[0], on: record.id)
    await phoneEventually("Selected helper") { model.chat?.chatID == ids[0] && !model.chatCatchingUp }
    #expect(row.chatForStatus(on: owner, in: model) == lead.chatID)
    var helper = snapshot.chats[0]
    helper.activeMs = 6
    helper.pendingApprovals = 1
    helper.state = .requiresAction
    try await host.pushHostEvent(.with { $0.chatUpserted = helper })
    await phoneEventually("Both waiting") { model.hosts.first?.work.chats.allSatisfy { $0.pendingApprovals == 1 } == true }
    let both = try current()
    #expect(both.chatForStatus(on: owner, in: model) == ids[0])
    #expect(row.chatForStatus(on: owner, in: model) == nil)
    helper.createdMs += 1
    try await host.pushHostEvent(.with { $0.chatUpserted = helper })
    await phoneEventually("Recreated chat") { model.hosts.first?.work.chats.first { $0.chatID == ids[0] }?.createdMs == helper.createdMs }
    #expect(both.chatForStatus(on: owner, in: model) == nil)
    #expect(model.chat?.chatID == ids[0])
}
