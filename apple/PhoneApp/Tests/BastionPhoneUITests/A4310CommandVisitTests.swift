import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a4310Load(_ setup: A710Setup) async throws -> (NeedsYouAsk, NeedsYouApproval) {
    try await setup.upsert(.requiresAction, pending: 1, lastSeq: 1)
    let model = setup.model
    func waiting() -> [NeedsYouAsk] {
        NeedsYouValues.of(hosts: model.hosts, facts: [:], answers: .init(), now: Date()).asks
    }
    await phoneEventually("one published command") { waiting().count == 1 }
    let ask = try #require(waiting().first)
    let target = try #require(NeedsYouCommandTarget.current(ask, model: model))
    let read = await NeedsYouApproval.read(ask, target: target, from: setup.notifier)
    // The host upsert also starts a notification lookup. Finish that independent
    // reader before replacing the fake host's reset for the next subscription.
    await phoneEventually("the notification read released its subscription") {
        !setup.notifier.watch.isFollowed(target.chat)
    }
    return (ask, try #require(read))
}

@MainActor @Test func a4310_onlyTheShownCommandIsSentAndRemovalAfterDispatchKeepsTheReceipt() async throws {
    for action in [PhoneNotificationAction.allow, .deny] {
        let session = a710_session(a710_request(input: #"{"command":"swift test"}"#))
        let setup = try await A710Setup.make(session: session, bundle: nil, inFront: true)
        defer { Task { await setup.end() } }
        let (ask, card) = try await a4310Load(setup)
        var visible = true
        let result = await card.answer(action, ask: ask, from: setup.notifier, visible: { visible }, dispatched: {
            // The row can leave the queue before the checked command's reply.
            visible = false
        })
        #expect(!visible)
        #expect(result == .done)
        let answers = await setup.answers()
        #expect(answers.count == 1)
        #expect(answers.first?.chatID == ask.chatID && answers.first?.requestID == card.request.requestID)
        #expect(answers.first?.decision == (action == .allow ? .allowOnce : .deny))
        #expect(setup.model.chat == nil)
        #expect(!setup.notifier.watch.isFollowed(card.target.chat))
    }
}

@MainActor @Test func a4310_refuseUnicodeEquivalentRequestBytesDuplicatesAndAnotherSessionRevision() async throws {
    let request = a710_request("réview", input: #"{"command":"swift test","description":"café"}"#, title: "Café", description: "résumé")
    let setup = try await A710Setup.make(session: a710_session(request), bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let (ask, card) = try await a4310Load(setup)
    let changes: [(inout BNSessionReset) -> Void] = [
        { $0.pendingApprovals[0].approvalRequested.requestID = "re\u{301}view" },
        { $0.pendingApprovals[0].approvalRequested.inputJson = "{\"command\":\"swift test\",\"description\":\"cafe\u{301}\"}" },
        { $0.pendingApprovals[0].approvalRequested.description_p = "re\u{301}sume\u{301}" },
        { $0.pendingApprovals[0].approvalRequested.title = "Cafe\u{301}" },
        { $0.pendingApprovals += $0.pendingApprovals },
        { $0.seq += 1 },
    ]
    for change in changes {
        var next = a710_session(request)
        change(&next)
        await setup.host.set(session: next, for: ask.chatID)
        let result = await card.answer(.allow, ask: ask, from: setup.notifier, visible: { true }, dispatched: {
            Issue.record("A changed request reached dispatch")
        })
        #expect(result == nil)
    }
    #expect(await setup.answers().isEmpty)
}

@MainActor @Test func a4310_recheckVisibleVisitAndConnectionInsideTheLastSendTask() async throws {
    let setup = try await A710Setup.make(session: a710_session(a710_request(input: #"{"command":"swift test"}"#)),
                                        bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let (ask, card) = try await a4310Load(setup)
    let model = setup.model
    for reconnect in [false, true] {
        var reachedSend = false
        let result = await card.answer(.deny, ask: ask, from: setup.notifier, visible: {
            // The deduplication marker appears after the second read, before the queued send.
            guard !model.answersOnTheirWay.isEmpty else { return true }
            reachedSend = true
            if reconnect { model.modelListsConnection[ask.recordID, default: 0] += 1 }
            return reconnect
        }, dispatched: {
            Issue.record("A retired card reached dispatch")
        })
        #expect(reachedSend)
        #expect(result == .failed)
        #expect(model.answersOnTheirWay.isEmpty)
    }
    #expect(await setup.answers().isEmpty)
    #expect(!setup.notifier.watch.isFollowed(card.target.chat))
}

@MainActor @Test func a4310_replacedNativeSessionAndInactivePhoneNeverSend() async throws {
    let setup = try await A710Setup.make(session: a710_session(a710_request(input: #"{"command":"swift test"}"#)),
                                        bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let (ask, card) = try await a4310Load(setup)
    setup.notifier.sceneChanged(active: false)
    let hidden = await card.answer(.allow, ask: ask, from: setup.notifier, visible: { true }, dispatched: {
        Issue.record("The inactive phone reached dispatch")
    })
    #expect(hidden == nil)
    setup.notifier.sceneChanged(active: true)
    var next = try #require(setup.model.hosts.first?.work.chats.first)
    next.nativeSessionID = "replacement"
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = next })
    await phoneEventually("native session changed") { setup.model.hosts.first?.work.chats.first?.nativeSessionID == "replacement" }
    let result = await card.answer(.allow, ask: ask, from: setup.notifier, visible: { true }, dispatched: {
        Issue.record("A replacement session reached dispatch")
    })
    #expect(result == nil)
    #expect(await setup.answers().isEmpty)
}
