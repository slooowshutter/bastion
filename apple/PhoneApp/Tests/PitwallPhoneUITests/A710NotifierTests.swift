import Foundation
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

// Card A710: `LocalNotifier` and `ApprovalWatch` on `PhoneModel` and the
// scripted host (CONTRACTS-7.md 7.1, 7.2, 7.4, 10), with a recording
// notification center. A "nothing" is checked by a later change that does
// notify: only that one is posted.

@MainActor @Test func a710_approvalAfterWatch() async throws {
    let setup = try await A710Setup.make(session: a710_session())
    defer { Task { await setup.end() } }
    try await setup.upsert(.requiresAction, pending: 1, lastSeq: 1)
    await phoneEventually("the notification of the approval") { setup.center.posted.count == 1 }
    let note = try #require(setup.center.posted.first)
    #expect(note.identifier == "chat-1:needsYou" && note.threadID == "chat-1")
    #expect(note.title == "Standings tie-break · Tie-break rule needs you")
    #expect(note.body == "Bash: rm -rf build")
    #expect(note.category == .approval)
    #expect(note.userInfo == ["h": phoneTestHostID, "c": "chat-1", "r": "req-1"])
    #expect(await setup.host.subscribes.contains("session:chat-1"), "the chat was watched to learn its approval")
    await phoneEventually("unwatched after") { await !setup.host.activeStreams().contains("session:chat-1") }
    #expect(setup.center.asks == 0, "allowed already: nothing asked")
}

@MainActor @Test func a710_noFinishedForUnwatched() async throws {
    let setup = try await A710Setup.make()
    defer { Task { await setup.end() } }
    try await setup.upsert(.idle, lastSeq: 2)
    try await setup.upsert(.requiresAction, lastSeq: 2)
    await phoneEventually("the needs you") { setup.center.posted.count == 1 }
    #expect(setup.center.identifiers == ["chat-1:needsYou"], "no finished for a chat whose stream the phone does not read")
}

@MainActor @Test func a710_finishedAndFailedOfTheChatOnScreen() async throws {
    let setup = try await A710Setup.make()
    defer { Task { await setup.end() } }
    setup.model.watchChat("chat-1", on: setup.record.id)
    await phoneEventually("current") { setup.model.chatCatchingUp == false && setup.model.chat?.state.chat.chatID == "chat-1" }
    for event in phoneTurn("turn-1", from: 1, status: .completed) { try await setup.host.pushSessionEvent(event, chat: "chat-1") }
    try await setup.upsert(.idle, lastSeq: 2)
    await phoneEventually("finished") { setup.center.identifiers == ["chat-1:finished"] }
    #expect(setup.center.posted.first?.title == "Standings tie-break · Tie-break rule finished")

    // The upsert comes before the end of the turn on the session stream:
    // the chat is held until the stream catches up, then "failed".
    setup.clock.advance(Limits.notifyMinGap)
    try await setup.upsert(.running, lastSeq: 2)
    await phoneEventually("working") { setup.notifier.memories[setup.record.id]?.previous?["chat-1"] == .working }
    try await setup.upsert(.idle, lastSeq: 4)
    try await Task.sleep(for: .milliseconds(200))
    #expect(setup.notifier.memories[setup.record.id]?.previous?["chat-1"] == .working, "held")
    #expect(setup.center.posted.count == 1)
    for event in phoneTurn("turn-2", from: 3, status: .failed) { try await setup.host.pushSessionEvent(event, chat: "chat-1") }
    await phoneEventually("failed") { setup.center.identifiers == ["chat-1:finished", "chat-1:failed"] }
}

@MainActor @Test func a710_endBeforeFirstTurnOnScreenIsFailed() async throws {
    let setup = try await A710Setup.make()
    defer { Task { await setup.end() } }
    setup.model.watchChat("chat-1", on: setup.record.id)
    await phoneEventually("current") { setup.model.chatCatchingUp == false && setup.model.chat?.state.chat.chatID == "chat-1" }
    var starting = PWAgentEvent()
    starting.seq = 1
    starting.sessionState.state = .starting
    var exited = PWAgentEvent()
    exited.seq = 2
    exited.sessionExited = PWSessionExited()
    try await setup.host.pushSessionEvent(starting, chat: "chat-1")
    try await setup.host.pushSessionEvent(exited, chat: "chat-1")
    try await setup.upsert(.exited, lastSeq: 2)
    await phoneEventually("failed") { setup.center.identifiers == ["chat-1:failed"] }
}

@MainActor @Test func a710_noCallWithoutBundle() async throws {
    var made = 0
    let center = A710Center()
    let setup = try await A710Setup.make(session: a710_session(), bundle: nil)
    // A second notifier on the same model, with no bundle identifier and a
    // center that counts each time it is made.
    let bare = LocalNotifier(model: setup.model, bundleIdentifier: nil, makeCenter: {
        made += 1
        return center
    })
    defer { Task { await setup.end() } }
    bare.begin()
    bare.sceneChanged(active: false)
    try await setup.upsert(.requiresAction, pending: 1, lastSeq: 1)
    await phoneEventually("the rule ran") { bare.memories[setup.record.id]?.previous?["chat-1"] == .needsYou }
    try await Task.sleep(for: .milliseconds(300))
    #expect(made == 0 && center.begun == 0 && center.asks == 0 && center.posted.isEmpty)
    #expect(bare.isOn == false && bare.notificationsOff == false)
    #expect(await bare.post(LocalNotifier.local(ChatNotification(chatID: "c", workspaceID: "w", kind: .finished, title: "t", body: ""), hostID: "h", approval: nil)) == false)
}

@MainActor @Test func a710_noNotificationForTheChatOnScreenInFront() async throws {
    let setup = try await A710Setup.make(inFront: true)
    defer { Task { await setup.end() } }
    setup.model.watchChat("chat-1", on: setup.record.id)
    await phoneEventually("current") { setup.model.chatCatchingUp == false && setup.model.chat?.state.chat.chatID == "chat-1" }
    try await setup.upsert(.requiresAction, lastSeq: 0)
    await phoneEventually("seen") { setup.notifier.memories[setup.record.id]?.previous?["chat-1"] == .needsYou }
    // The same in the background: posted.
    try await setup.upsert(.running, lastSeq: 0)
    setup.notifier.sceneChanged(active: false)
    try await setup.upsert(.requiresAction, lastSeq: 0)
    await phoneEventually("posted in the background") { setup.center.posted.count == 1 }
    #expect(setup.center.identifiers == ["chat-1:needsYou"])
}

@MainActor @Test func a710_nothingAfterTheConnectionsStopped() async throws {
    let setup = try await A710Setup.make()
    defer { Task { await setup.end() } }
    // The keep ended (section 10): the stop, then the presence is not active.
    setup.model.setActive(false, chatID: nil)
    try await setup.upsert(.requiresAction, lastSeq: 0)
    await phoneEventually("no before") { setup.notifier.memories[setup.record.id]?.previous == nil }
    await setup.model.stop()
    #expect(setup.model.hosts.first?.state == .disconnected)
    try await Task.sleep(for: .milliseconds(300))
    #expect(setup.center.posted.isEmpty)
}

@MainActor @Test func a710_notShownWhenOpenedDuringTheWait() async throws {
    let setup = try await A710Setup.make(session: a710_session())
    defer { Task { await setup.end() } }
    await setup.host.hold("session:chat-1")
    try await setup.upsert(.requiresAction, pending: 1, lastSeq: 1)
    await phoneEventually("the watch subscribed") { await setup.host.subscribes.contains("session:chat-1") }
    // The owner opens the app on that chat while the approval is learned.
    setup.notifier.sceneChanged(active: true)
    setup.model.watchChat("chat-1", on: setup.record.id)
    try await setup.host.release("session:chat-1")
    await phoneEventually("current") { setup.model.chatCatchingUp == false && setup.model.chat?.state.approvals.count == 1 }
    try await Task.sleep(for: .milliseconds(300))
    #expect(setup.center.posted.isEmpty)
    #expect(setup.notifier.memories[setup.record.id]?.lastShown["chat-1"] == nil, "not shown: no gap")
    #expect(await setup.host.activeStreams().contains("session:chat-1"), "the chat on screen stays watched")
}
