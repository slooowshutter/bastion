import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3203_labelsDescribeOnlyTheRecordedDecision() {
    func label(_ outcome: BNApprovalOutcome, _ source: BNApprovalBy) -> String {
        PhoneApprovalOutcome.label(outcome, by: source)
    }
    #expect(label(.allowOnce, .user) == "You allowed once")
    #expect(label(.allowSession, .user) == "You allowed for this chat")
    #expect(label(.allowAlways, .user) == "You allowed always")
    #expect(label(.deny, .user) == "You denied")
    #expect(label(.denyAndStop, .user) == "You chose Deny and stop")
    #expect(label(.cancelled, .agent) == "Agent cancelled the request")
    #expect(label(.expired, .processEnd).contains("process ended"))
    #expect(label(.expired, .timeLimit).contains("timed out"))
    #expect(label(.allowOnce, .agent) == "Agent allowed once")
    #expect(label(.allowSession, .unspecified).contains("Unknown source"))
    #expect(label(.UNRECOGNIZED(404), .user) == "Approval outcome unknown")
}

@Test func a3203_fixtureMapsChoicesAndRefusesUnsupportedReplies() throws {
    var request = BNApprovalRequested()
    request.options = [.allowOnce, .deny]
    var answer = BNAnswerApproval()
    answer.decision = .deny
    #expect(try FixtureWorld.outcome(answer, for: request) == .deny)
    answer.decision = .allowSession
    #expect(throws: FixtureRefusal.self) { try FixtureWorld.outcome(answer, for: request) }
    answer.choiceID = "session"
    #expect(throws: FixtureRefusal.self) { try FixtureWorld.outcome(answer, for: request) }
    request.choices = [.with { $0.id = "session"; $0.kind = .allowSession }, .with { $0.id = "deny"; $0.kind = .deny }]
    #expect(try FixtureWorld.outcome(answer, for: request) == .allowSession)
    answer.choiceID = "deny"
    #expect(try FixtureWorld.outcome(answer, for: request) == .deny)
    request.choices[0].id = "deny"
    #expect(throws: FixtureRefusal.self) { try FixtureWorld.outcome(answer, for: request) }
}

@MainActor @Test func a3203_pairedFixtureRejectsUnknownAnswersAndKeepsTheDenialThroughReplay() async throws {
    let temp = try PhoneTempFolder().make()
    defer { temp.remove() }
    let folder = try FixtureHost.folder(in: temp.url)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in FixtureDialer() },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    let record = FixtureHost.recordID
    let chat = PhoneChatSample.tabs[0].id
    let space = PhoneSample.chatWorkspace.id
    func outcomes() -> [ChatCommandApproval] {
        let blocks = PhoneRoot.chatValues(of: model, recordID: record, workspaceID: space)?.blocks ?? []
        return blocks.flatMap { $0.commandApprovals.values }
    }
    await phoneEventually("paired fixture connected") { model.hosts.first?.state == .ready }
    model.watchChat(chat, on: record)
    await phoneEventually("the sample approval") { model.chat?.state.approvals.count == 1 && !model.chatCatchingUp }
    #expect(outcomes().isEmpty)
    let connection = try #require(model.connection(ofRecord: record))
    await #expect(throws: (any Error).self) { try await connection.answerApproval("req-1", in: chat, decision: .allowSession) }
    #expect(model.chat?.state.approvals.count == 1 && outcomes().isEmpty)
    model.answer(chatID: chat, requestID: "req-1", decision: .deny, choiceID: "")
    await phoneEventually("the decision reached the transcript") { model.chat?.state.approvals.isEmpty == true && !model.chatCatchingUp }
    #expect(outcomes().map(\.outcome) == [.deny] && outcomes().map(\.by) == [.user])
    model.watchChat(PhoneChatSample.tabs[1].id, on: record)
    await phoneEventually("the other tab is current") { !model.chatCatchingUp }
    #expect(outcomes().isEmpty)
    model.watchChat(chat, on: record)
    await phoneEventually("denial replay") { !model.chatCatchingUp && model.chat?.state.chat.chatID == chat }
    #expect(outcomes().map(\.outcome) == [.deny])
    await model.stop()
}

@MainActor private func a3203Blocks(input: String, chatID: String = "current") throws -> [PhoneChatEntry] {
    var state = ChatState()
    state.chat.chatID = "current"
    for var event in try FixtureContent.conversation() {
        if event.itemID == "tool-2" {
            if case .itemCompleted? = event.body { event.itemCompleted.item.inputJson = input }
            if case .approvalRequested? = event.body { event.approvalRequested.inputJson = input }
        }
        ChatStore.apply(&state, event)
        if case .approvalRequested? = event.body {
            ChatStore.apply(&state, .with {
                $0.seq = event.seq + 1
                $0.turnID = event.turnID
                $0.approvalResolved.requestID = "req-1"
                $0.approvalResolved.outcome = .allowOnce
                $0.approvalResolved.by = .user
            })
        }
    }
    return PhoneRoot.chatBlocks(
        ChatRows.make(state, timeZone: .current, locale: .current), state: state, chatID: chatID,
        machine: .home, answers: [:], failed: [])
}

@MainActor @Test func a3203_neverUsesTheRawInputFallbackOrAnotherChat() throws {
    let bad = try a3203Blocks(input: #"{"description":"Not a command"}"#)
    let other = try a3203Blocks(input: #"{"command":"swift test"}"#, chatID: "another")
    #expect((bad + other).allSatisfy { $0.commandApprovals.isEmpty })
}

#if os(macOS)
import AppKit

@MainActor @Test func a3203_accessibleOutcomeMarksInvisibleCommandCharacters() throws {
    let blocks = try a3203Blocks(input: #"{"command":"swift\u202etest","description":"No raw input"}"#)
    let group = try #require(blocks.first { !$0.commandApprovals.isEmpty })
    guard case .tool(_, _, let steps) = group.block else { Issue.record("Missing tool group"); return }
    let step = try #require(steps.first { $0.id == "tool-2" })
    let result = try #require(group.commandApprovals[step.id])
    let line = PhoneApprovalOutcome(result: result, command: step.input).accessibilityIdentifier("result")
    let (window, view) = PhoneSnapshot.laidOutView(of: line.frame(width: 320), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { withExtendedLifetime(window) {} }
    let node = try #require(a3012Nodes(view).first { $0.id == "result" })
    let label = node.object.accessibilityLabel?() ?? ""
    #expect(label == "You allowed once, swift⟨U+202E⟩test")
}
#endif
