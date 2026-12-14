import Foundation
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

@MainActor private final class A3933Browser {
    let setup: A710Setup
    let controls: PhoneAgentControls
    var visible = true
    var selected = true

    private init(_ setup: A710Setup) {
        self.setup = setup
        controls = PhoneAgentControls(setup.model)
    }

    static func make(gate: A710Gate = A710Gate()) async throws -> A3933Browser {
        let session = a710_session(a710_request(input: #"{"command":"swift test"}"#))
        let setup = try await A710Setup.make(session: session, bundle: nil, inFront: true, gate: gate, start: false)
        var snapshot = phoneSnapshot(chatState: .requiresAction, lastSeq: 1)
        snapshot.projects[0].kind = .git
        snapshot.projects[0].createdMs = 1
        snapshot.workspaces[0].createdMs = 2
        snapshot.agents = AgentSamples.agents.filter { $0.agentID == "claude" }
        snapshot.chats[0].agent = "claude"
        snapshot.chats[0].createdMs = 3
        snapshot.chats[0].activeMs = 20
        snapshot.chats[0].pendingApprovals = 1
        for index in 1...2 {
            var earlier = snapshot.chats[0]
            earlier.chatID = "earlier-\(index)"
            earlier.activeMs = 4 + UInt64(index)
            snapshot.chats.append(earlier)
        }
        await setup.host.set(snapshot: snapshot)
        setup.model.start()
        setup.model.setActive(true, chatID: nil)
        setup.notifier.sceneChanged(active: true)
        await phoneEventually("published three asks") {
            guard let host = setup.model.hosts.first else { return false }
            return host.state == .ready && !host.catchingUp && host.work.chats.count == 3
        }
        return A3933Browser(setup)
    }

    func review() throws -> PhoneAgentApproval {
        let model = setup.model
        let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date())
        #expect(!PhoneHomeNeedsChat.live(rows, model: model).contains { $0.chatID == "chat-1" })
        let home = PhoneHomeValues.of(rows: rows, needsYou: 3, machines: [])
        let details = controls.details(in: home)
        let row = try #require(rows.first)
        let target = try #require(details.agents(row).first { $0.chat.id == "chat-1" }?.target)
        let family = try #require(PhoneAgentFamily(target, in: details))
        let access = controls.toolAccess(family.id, in: home) { [self] in selected }
        let source = try #require(access)
        let route = PhoneAgentApproval.Route(notifier: setup.notifier, visible: { [self] in visible })
        return try #require(PhoneAgentApproval(route, access: source))
    }
}

@MainActor @Test func a3933_reviewOutsideTheShortlistSendsOneExactAnswerAndReleasesItsWatch() async throws {
    for action in [PhoneNotificationAction.allow, .deny] {
        let browser = try await A3933Browser.make()
        let setup = browser.setup
        defer { Task { await setup.end() } }
        let review = try browser.review()
        let visit = PhoneAgentApproval.Visit(review)
        #expect(await setup.answers().isEmpty)
        let shown = await visit.read()
        let card = try #require(shown)
        #expect(card.command == "swift test")
        #expect(!setup.notifier.watch.isFollowed(card.target.chat))
        let first = Task { await visit.answer(action, card: card) }
        await phoneEventually("second verification") {
            await setup.host.subscribes.filter { $0 == "session:chat-1" }.count >= 2
        }
        let other = await visit.answer(action == .deny ? .allow : .deny, card: card)
        #expect(other == nil)
        #expect(await first.value == .done)
        let answers = await setup.answers()
        #expect(answers.count == 1)
        #expect(answers.first?.chatID == "chat-1")
        #expect(answers.first?.requestID == card.request.requestID)
        #expect(answers.first?.decision == (action == .allow ? .allowOnce : .deny))
        #expect(answers.first?.choiceID == "")
        #expect(setup.model.chat == nil)
        #expect(!setup.notifier.watch.isFollowed(card.target.chat))
    }
}

@MainActor @Test func a3933_refuseMissingLongCutDuplicateAndWrongRevisionCommands() async throws {
    let browser = try await A3933Browser.make()
    let setup = browser.setup
    defer { Task { await setup.end() } }
    let review = try browser.review()
    let long = String(repeating: "x", count: Limits.notifyApprovalTextMax)
    var duplicate = a710_session(a710_request(input: #"{"command":"swift test"}"#))
    duplicate.pendingApprovals += duplicate.pendingApprovals
    var late = a710_session(a710_request(input: #"{"command":"swift test"}"#))
    late.seq += 1
    for session in [a710_session(a710_request(input: "{}")),
                    a710_session(a710_request(input: "{\"command\":\"\(long)\"}")),
                    a710_session(a710_request(input: #"{"command":"swift test"}"#, cut: true)),
                    a710_session(a710_request(input: #"{"command":"swift test","extra":true}"#)),
                    duplicate, late] {
        await setup.host.set(session: session, for: "chat-1")
        let card = await PhoneAgentApproval.Visit(review).read()
        #expect(card == nil)
    }
    #expect(await setup.answers().isEmpty)
}

@MainActor @Test func a3933_noAnswerAfterReplacedRequestVisitPairingOrSession() async throws {
    let browser = try await A3933Browser.make()
    let setup = browser.setup
    defer { Task { await setup.end() } }
    let review = try browser.review()
    let visit = PhoneAgentApproval.Visit(review)
    let shown = await visit.read()
    let card = try #require(shown)
    let other = a710_session(a710_request(input: #"{"command":"swift build"}"#))
    await setup.host.set(session: other, for: "chat-1")
    #expect(await visit.answer(.allow, card: card) == nil)
    let closed = PhoneAgentApproval.Visit(review)
    closed.close()
    #expect(await closed.answer(.deny, card: card) == nil)
    browser.visible = false
    #expect(!review.current)
    browser.visible = true
    browser.selected = false
    #expect(!review.current)
    browser.selected = true
    let connection = setup.model.modelListsConnection[setup.record.id, default: 0]
    setup.model.modelListsConnection[setup.record.id] = connection + 1
    #expect(!review.current)
    let reconnected = try browser.review()
    var next = review.id.published
    next.lastSeq += 1
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = next })
    await phoneEventually("the replacement revision arrived") { !reconnected.current }
    #expect(await setup.answers().isEmpty)
}

@MainActor @Test func a3933_anIdenticalChatAndRequestOnAnotherRecordCannotBorrowTheReview() async throws {
    let first = try await A3933Browser.make()
    defer { Task { await first.setup.end() } }
    let second = try await A3933Browser.make()
    defer { Task { await second.setup.end() } }
    let visit = PhoneAgentApproval.Visit(try first.review())
    let other = PhoneAgentApproval.Visit(try second.review())
    let left = await visit.read()
    let right = await other.read()
    let card = try #require(left)
    let same = try #require(right)
    #expect(card.request == same.request)
    #expect(card.target.chat.chatID == same.target.chat.chatID)
    #expect(card.target.chat.recordID != same.target.chat.recordID)
    #expect(await visit.answer(.allow, card: same) == nil)
    #expect(await other.answer(.deny, card: card) == nil)
    let unreviewed = PhoneAgentApproval.Visit(try first.review())
    #expect(await unreviewed.answer(.allow, card: card) == nil)
    #expect(await first.setup.answers().isEmpty)
    #expect(await second.setup.answers().isEmpty)
}

@MainActor @Test func a3933_aLateRefreshCannotAnswerAfterDismissal() async throws {
    let browser = try await A3933Browser.make()
    let setup = browser.setup
    defer { Task { await setup.end() } }
    let review = try browser.review()
    let visit = PhoneAgentApproval.Visit(review)
    let shown = await visit.read()
    let card = try #require(shown)
    let stream = "session:" + card.target.chat.chatID
    await setup.host.hold(stream)
    let sending = Task { await visit.answer(.deny, card: card) }
    await phoneEventually("confirmation waits on the exact session") {
        await setup.host.waiting.contains { $0.subscribe.stream == stream }
    }
    visit.close()
    try await setup.host.release(stream)
    #expect(await sending.value == nil)
    #expect(await setup.answers().isEmpty)
    #expect(!setup.notifier.watch.isFollowed(card.target.chat))
}

@MainActor @Test func a3933_whileAnAnswerIsPendingAnotherVisitCannotReplaceIt() async throws {
    let gate = A710Gate()
    let browser = try await A3933Browser.make(gate: gate)
    let setup = browser.setup
    defer { Task { await setup.end() } }
    let review = try browser.review()
    let visit = PhoneAgentApproval.Visit(review)
    let shown = await visit.read()
    let card = try #require(shown)
    await gate.set(swallow: true)
    let sending = Task { await visit.answer(.allow, card: card) }
    await phoneEventually("one exact decision pending") { await gate.swallowed == 1 }
    let other = PhoneAgentApproval.Visit(review)
    #expect(await other.read() == nil)
    #expect(await other.answer(.deny, card: card) == nil)
    #expect(await gate.swallowed == 1)
    visit.close()
    sending.cancel()
    await setup.model.stop()
    #expect(await sending.value == nil)
    #expect(!review.current)
}

#if os(macOS)
@MainActor @Test func a3933_compactReviewButtonUsesTheLiveSelection() async throws {
    let browser = try await A3933Browser.make()
    defer { Task { await browser.setup.end() } }
    let review = try browser.review()
    let view = PhoneAgentApprovalButton(review: review).frame(width: 320)
    let (window, root) = PhoneSnapshot.laidOutView(of: view, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    #expect(a3012Nodes(root).contains { $0.id == "inspect.approval" })
    #expect(await browser.setup.answers().isEmpty)
}
#endif
