import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

// Card A710: the buttons of a notification and its tap (CONTRACTS-7.md 7.6,
// 13), through the one delegate (`A710Center.respond`) and `PhoneModel`, on
// the scripted host.

/// The setup, after the notification of the approval of "chat-1" was posted.
@MainActor private func a710a_posted(_ request: BNApprovalRequested = a710_request(), actionWait: TimeInterval = 5) async throws -> A710Setup {
    let setup = try await A710Setup.make(session: a710_session(request), actionWait: actionWait)
    try await setup.upsert(.requiresAction, pending: 1, lastSeq: 1)
    await phoneEventually("the notification of the approval") { setup.center.posted.count == 1 }
    await phoneEventually("unwatched after") { await !setup.host.activeStreams().contains("session:chat-1") }
    return setup
}

@MainActor private func a710a_respond(_ setup: A710Setup, _ action: PhoneNotificationAction?, _ payload: PushPayload) async throws {
    let respond = try #require(setup.center.respond, "the notifier is the delegate")
    await respond(PhoneNotificationResponse(action: action, payload: payload))
}

@MainActor @Test func a710_allowSendsAnswer() async throws {
    let setup = try await a710a_posted()
    defer { Task { await setup.end() } }
    #expect(setup.center.posted.first?.category == .approval)
    // Two deliveries of the same action at once, then a third after: one answer.
    async let first: Void = a710a_respond(setup, .allow, a710_payload())
    async let second: Void = a710a_respond(setup, .allow, a710_payload())
    _ = try await (first, second)
    try await a710a_respond(setup, .allow, a710_payload())
    let answers = await setup.answers()
    #expect(answers.count == 1)
    #expect(answers.first?.chatID == "chat-1" && answers.first?.requestID == "req-1")
    #expect(answers.first?.decision == .allowOnce && answers.first?.choiceID == "")
    #expect(setup.center.posted.count == 1, "no notification of a failure")
    let key = PhoneApprovalKey(chatID: "chat-1", requestID: "req-1")
    #expect(setup.model.answersOnTheirWay[key] == nil && !setup.model.failedAnswers.contains(key), "ended: the model keeps nothing of it")
}

@MainActor @Test func a710_allowOnlyForWhatWasShownWithAllow() async throws {
    // "Deny" alone was shown: an "Allow" answers nothing.
    let setup = try await a710a_posted(a710_request(cut: true))
    defer { Task { await setup.end() } }
    #expect(setup.center.posted.first?.category == .denyOnly)
    try await a710a_respond(setup, .allow, a710_payload())
    // An "Allow" of a push, and one for another request or host: nothing.
    try await a710a_respond(setup, .allow, a710_payload(push: true))
    try await a710a_respond(setup, .allow, a710_payload("req-2"))
    try await a710a_respond(setup, .deny, PushPayload(hostID: "another-host", chatID: "chat-1", kind: nil, requestID: "req-1", isPush: false))
    try await a710a_respond(setup, .deny, a710_payload(nil))
    #expect(await setup.answers().isEmpty)
    // Each refusal of a pressed button tells the owner.
    #expect(setup.center.posted.count == 6)
    #expect(setup.center.posted.dropFirst().allSatisfy { $0.identifier == "chat-1:answer" && $0.category == nil })
    #expect(setup.center.posted[4].body == "Your answer did not reach your Mac. Open Bastion to answer it.", "an unknown host")
    // "Deny" of a request that does not wait: nothing, with no word.
    try await a710a_respond(setup, .deny, a710_payload("req-9"))
    #expect(await setup.answers().isEmpty)
    #expect(setup.center.posted.count == 6)
}

@MainActor @Test func a710_denyActionSendsDeny() async throws {
    // A push (A719): the phone never showed the request; it reads it whole
    // on the stream of the chat before it denies.
    let setup = try await A710Setup.make(session: a710_session(a710_request(options: [], choices: [("yes", .allowOnce), ("no", .deny)])))
    defer { Task { await setup.end() } }
    try await setup.upsert(.requiresAction, pending: 1, lastSeq: 1)
    await phoneEventually("posted") { setup.center.posted.count == 1 }
    try await a710a_respond(setup, .deny, a710_payload(push: true))
    let answers = await setup.answers()
    #expect(answers.map(\.decision) == [.deny])
    #expect(answers.first?.choiceID == "no" && answers.first?.requestID == "req-1")
    await phoneEventually("unwatched after") { await !setup.host.activeStreams().contains("session:chat-1") }
}

@MainActor @Test func a710_answerThatDoesNotReachNotifies() async throws {
    let setup = try await a710a_posted(actionWait: 0.5)
    defer { Task { await setup.end() } }
    // The keep ended: the connections stopped; the host now refuses the phone.
    await setup.model.stop()
    setup.model.setActive(false, chatID: nil)
    await setup.host.set(rejectCode: .revoked)
    try await a710a_respond(setup, .allow, a710_payload())
    #expect(await setup.answers().isEmpty)
    #expect(setup.center.posted.count == 2)
    let note = try #require(setup.center.posted.last)
    #expect(note.body == "Your answer did not reach Home Mac. Open Bastion to answer it.")
    #expect(note.category == nil && note.userInfo == ["h": phoneTestHostID, "c": "chat-1"])
    #expect(note.identifier == "chat-1:answer" && note.threadID == "chat-1")
}

@MainActor @Test func a710_actionConnectsWhenStopped() async throws {
    let setup = try await a710a_posted()
    defer { Task { await setup.end() } }
    await setup.model.stop()
    setup.model.setActive(false, chatID: nil)
    try await a710a_respond(setup, .deny, a710_payload())
    #expect(await setup.answers().map(\.decision) == [.deny])
    // Started for the action only: stopped again.
    #expect(setup.model.hosts.first?.state == .disconnected)
}

@MainActor @Test func a710_tapOpensTheChat() async throws {
    let setup = try await a710a_posted()
    defer { Task { await setup.end() } }
    try await a710a_respond(setup, nil, a710_payload(nil))
    #expect(setup.notifier.opening == a710_payload(nil))
    let route = PhoneRoot.notificationRoute(setup.notifier.opening, hosts: setup.model.hosts)
    #expect(route == .open(recordID: setup.record.id, workspaceID: "ws-1", chatID: "chat-1"))
    var path: [PhoneLiveRoute] = []
    PhoneRoot.openNotification(route, model: setup.model, notifier: setup.notifier) { path = $0 }
    #expect(path == [.chat(recordID: setup.record.id, workspaceID: "ws-1")])
    #expect(setup.model.chat?.chatID == "chat-1" && setup.notifier.opening == nil)
    // An unknown host, or a chat that a current host does not list: dropped.
    let other = PushPayload(hostID: "another-host", chatID: "chat-1", kind: nil, requestID: nil, isPush: false)
    #expect(PhoneRoot.notificationRoute(other, hosts: setup.model.hosts) == .drop)
    let gone = PushPayload(hostID: phoneTestHostID, chatID: "chat-gone", kind: nil, requestID: nil, isPush: false)
    #expect(PhoneRoot.notificationRoute(gone, hosts: setup.model.hosts) == .drop)
    #expect(PhoneRoot.notificationRoute(gone, hosts: []) == .wait)
    #expect(PhoneRoot.notificationRoute(nil, hosts: setup.model.hosts) == .none)
}

@MainActor @Test func a710_permissionAskedAtTheFirstPostOnce() async throws {
    let center = A710Center()
    center.state = .notAsked
    center.grant = false
    let setup = try await A710Setup.make(center: center)
    defer { Task { await setup.end() } }
    #expect(center.begun == 1 && center.asks == 0, "nothing asked at the start")
    #expect(setup.notifier.notificationsOff == false)
    try await setup.upsert(.requiresAction, lastSeq: 0)
    await phoneEventually("asked at the first post") { center.asks == 1 }
    await phoneEventually("row 25") { setup.notifier.notificationsOff }
    #expect(center.posted.isEmpty, "refused: nothing shown")
    // Not shown: no gap. The next one is not shown either, and nothing asks again.
    try await setup.upsert(.running, lastSeq: 0)
    try await setup.upsert(.requiresAction, lastSeq: 0)
    try await Task.sleep(for: .milliseconds(300))
    #expect(center.asks == 1 && center.posted.isEmpty)
    #expect(setup.notifier.memories[setup.record.id]?.lastShown["chat-1"] == nil)
}
