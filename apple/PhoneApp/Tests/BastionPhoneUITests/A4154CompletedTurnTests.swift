import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4154_startHidesTheOldBadgeButOnlyCompletionReplacesTheResult() async throws {
    var snapshot = phoneSnapshot(lastSeq: 0)
    snapshot.workspaces[0].createdMs = 1
    snapshot.chats[0].createdMs = 2
    var reset = phoneSession()
    reset.chat = snapshot.chats[0]
    let setup = try await A710Setup.make(session: reset, bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let id = snapshot.chats[0].chatID
    await setup.host.set(snapshot: snapshot)
    model.start()
    await phoneEventually("ready host") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    model.watchChat(id, on: setup.record.id)
    await phoneEventually("current session") { model.chat?.state.chat.chatID == id && !model.chatCatchingUp }
    for event in phoneTurn("previous", from: 1, status: .failed) {
        try await setup.host.pushSessionEvent(event, chat: id)
    }
    await phoneEventually("previous failure") { model.chatFacts[id]?.lastTurnFailed == true }
    let chat = snapshot.chats[0]
    #expect(PhoneRoot.dot(of: chat, facts: model.chatFacts, on: model.hosts.first) == .error)
    let next = phoneTurn("next", from: 3, status: .completed)
    try await setup.host.pushSessionEvent(next[0], chat: id)
    await phoneEventually("start delivered") { model.chatFacts[id]?.seenSeq == 3 }
    #expect(model.chatFacts[id]?.lastTurnFailed == true)
    #expect(PhoneRoot.dot(of: chat, facts: model.chatFacts, on: model.hosts.first) != .error)
    try await setup.host.pushSessionEvent(next[1], chat: id)
    await phoneEventually("completed successfully") { model.chatFacts[id]?.lastTurnFailed == false }
    #expect(model.chatFacts[id]?.seenSeq == 4)
}
