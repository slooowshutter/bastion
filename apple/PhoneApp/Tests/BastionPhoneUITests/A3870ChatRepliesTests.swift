import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3870_backgroundPreviewsRequireTheSameSheetAndNeverWatchOrMarkRead() async throws {
    let workspace = BastionID.make()
    let foreground = BastionID.make()
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let record = setup.record.id
    var snapshot = phoneSnapshot(workspace: workspace, chat: foreground)
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].createdMs = 2
    snapshot.chats[0].createdMs = 3
    var sibling = snapshot.chats[0]
    sibling.chatID = BastionID.make()
    sibling.title = "Recorded chat"
    sibling.createdMs = 4
    sibling.lastSeq = 10
    snapshot.chats.append(sibling)
    var reset = phoneSession(chat: foreground)
    reset.chat = snapshot.chats[0]
    await setup.host.set(snapshot: snapshot)
    await setup.host.set(session: reset, for: foreground)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("workspace published") { model.hosts.first?.work.chats.count == 2 }
    model.watchChat(foreground, on: record)
    func current() -> PhoneAgentCalls? {
        guard let values = PhoneRoot.chatValues(of: model, recordID: record, workspaceID: workspace) else { return nil }
        return PhoneAgentCalls(model, values: values)
    }
    await phoneEventually("session agrees with the published chats") { current() != nil }
    let history = try #require(current())
    let source = try #require(history.replySource())
    #expect(source.target.siblings == [sibling])
    let watches = await setup.host.subscribes
    let held = model.chat
    let values = try #require(PhoneRoot.chatValues(of: model, recordID: record, workspaceID: workspace))
    var stale = values.tabs
    stale.removeAll { $0.id == sibling.chatID }
    let missing = PhoneChatReplies(model, current: history.id, connection: history.connection, tabs: stale)
    #expect(missing == nil)
    let hidden = await source.fetch { false }
    #expect(hidden == nil)
    func reads() async -> [BNReadChatPreview] {
        await setup.host.commands.compactMap {
            if case .readChatPreview(let target) = $0 { return target }
            return nil
        }
    }
    #expect(await reads().isEmpty)
    _ = await source.fetch { current()?.replySource()?.target == source.target }
    let requests = await reads()
    #expect(requests.count == 1 && requests.first?.chatID == sibling.chatID)
    #expect(requests.first?.throughSeq == sibling.lastSeq && requests.first?.workspaceID == workspace)
    sibling.lastSeq += 1
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = sibling })
    await phoneEventually("cursor invalidated") { current()?.replySource()?.target != source.target }
    _ = await source.fetch { current()?.replySource()?.target == source.target }
    #expect(await reads() == requests)
    #expect(model.chat === held && model.chat?.chatID == foreground)
    #expect(await setup.host.subscribes == watches)
    #expect(await setup.answers().isEmpty)
}
