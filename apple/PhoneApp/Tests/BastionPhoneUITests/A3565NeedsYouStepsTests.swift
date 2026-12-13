import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private func a3565Tool(_ seq: UInt64, _ id: String, _ status: BNToolStatus) -> BNAgentEvent {
    var event = BNAgentEvent()
    event.seq = seq
    event.itemID = id
    event.turnID = "current"
    event.itemCompleted.item = .with {
        $0.itemID = id
        $0.kind = .toolCall
        $0.status = status
        $0.toolKind = .execute
        $0.name = "Bash"
        $0.title = "private title"
        $0.inputJson = #"{"command":"private command"}"#
        $0.output = "private first\nprivate second"
    }
    return event
}

@MainActor private func a3565Watch(_ setup: A710Setup) async {
    setup.model.watchChat("chat-1", on: setup.record.id)
    await phoneEventually("the exact held session") {
        setup.model.chat?.state.chat.chatID == "chat-1" && !setup.model.chatCatchingUp
    }
}

@MainActor @Test func a3565_delayedApprovalMustMatchEveryPartOfTheDisplayedRequestAndHost() async throws {
    var reset = phoneSession()
    reset.chat.state = .requiresAction
    let setup = try await A710Setup.make(session: reset, bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let model = setup.model
    await a3565Watch(setup)
    try await setup.upsert(.requiresAction, pending: 1, lastSeq: 3)
    await phoneEventually("the host reports an approval ahead of its session") {
        model.hosts.first?.work.chats.first?.pendingApprovals == 1
    }
    let ask = try #require(NeedsYouValues.of(hosts: model.hosts, facts: [:], answers: .init(), now: Date()).asks.first)
    let target = try #require(NeedsYouCommandTarget.current(ask, model: model))
    let request = a710_request(input: #"{"command":"swift test"}"#)
    let card = try #require(NeedsYouApproval(request, for: target))
    let watches = await setup.host.subscribes
    let proof = { NeedsYouSteps.current(in: model, approval: (ask, card)) }
    #expect(proof() == nil)
    try await setup.host.pushSessionEvent(a3565Tool(1, "read", .completed), chat: "chat-1")
    try await setup.host.pushSessionEvent(a3565Tool(2, "requested", .awaitingApproval), chat: "chat-1")
    var event = BNAgentEvent()
    event.seq = 3
    event.turnID = "current"
    event.itemID = "requested"
    event.approvalRequested = request
    try await setup.host.pushSessionEvent(event, chat: "chat-1")
    await phoneEventually("the held session catches up") { model.chat?.state.lastSeq == 3 }
    let run = try #require(proof())
    #expect(run.title == "Before it asked" && run.steps.map(\.preview) == ["2 lines of output"])
    #expect(!String(reflecting: run.steps).contains("private"))
    var changed = request
    changed.inputJson = #"{"command":"swift build"}"#
    let replacement = try #require(NeedsYouApproval(changed, for: target))
    #expect(NeedsYouSteps.current(in: model, approval: (ask, replacement)) == nil)
    changed.server = "unsupported"
    #expect(NeedsYouApproval(changed, for: target) == nil)
    var other = try #require(model.hosts.first)
    other.record.id = "different record"
    var elsewhere = ask
    elsewhere.recordID = other.id
    let wrong = try #require(NeedsYouCommandTarget(elsewhere, on: other, connection: target.connection))
    let different = try #require(NeedsYouApproval(request, for: wrong))
    #expect(NeedsYouSteps.current(in: model, approval: (elsewhere, different)) == nil)
    var opened: [PhoneChatRef] = []
    run.open(in: model, approval: (ask, card)) { ref, workspace in
        #expect(workspace == "ws-1")
        opened.append(ref)
    }
    #expect(opened == [target.chat] && model.answersOnTheirWay.isEmpty)
    #expect(await setup.host.subscribes == watches)
    #expect(await setup.answers().isEmpty)
    try await setup.upsert(.requiresAction, pending: 1, lastSeq: 4)
    await phoneEventually("the old approval is stale") { model.hosts.first?.work.chats.first?.lastSeq == 4 }
    #expect(proof() == nil)
    run.open(in: model, approval: (ask, card)) { ref, _ in opened.append(ref) }
    #expect(opened == [target.chat])
    model.unwatchChat()
    #expect(proof() == nil && model.chat == nil)
}

@MainActor @Test func a3565_failedRunRendersOnlyOnAVisibleMatchingOwnerAndOpensWithoutASend() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    let model = setup.model
    await a3565Watch(setup)
    let watches = await setup.host.subscribes
    try await setup.host.pushSessionEvent(a3565Tool(1, "attempt", .failed), chat: "chat-1")
    try await setup.upsert(.idle, lastSeq: 1)
    await phoneEventually("tool failure") { model.chat?.state.lastSeq == 1 }
    #expect(NeedsYouSteps.current(in: model) == nil)
    let failed = try #require(phoneTurn("current", from: 1, status: .failed).last)
    try await setup.host.pushSessionEvent(failed, chat: "chat-1")
    try await setup.upsert(.idle, lastSeq: 2)
    await phoneEventually("the failed turn is verified") { model.chat?.state.lastSeq == 2 && model.hosts.first?.work.chats.first?.lastSeq == 2 }
    let run = try #require(NeedsYouSteps.current(in: model))
    #expect(run.title == "Before it stopped" && run.steps.first?.status == .failed)
    #expect(run.matches(.init()) && !run.matches(.init(kind: .test)))
    #expect(!run.matches(.init(recordID: "different record")))
    #expect(!run.matches(.init(projectID: .init(recordID: setup.record.id, projectID: "elsewhere"))))
    var opened: [PhoneChatRef] = []
    let open: @MainActor () -> Void = { run.open(in: model) { ref, _ in opened.append(ref) } }
    #if os(macOS)
    let (window, view) = PhoneSnapshot.laidOutView(
        of: NeedsYouStepsView(run: run, open: open).frame(width: PhoneTheme.Drawer.width),
        dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let elements = a3012Nodes(view)
    #expect(elements.contains { $0.id == "needsYou.before.step.0" })
    let button = try #require(elements.first { $0.id == "needsYou.before.open" })
    #expect(button.press())
    #else
    open()
    #endif
    #expect(opened == [PhoneChatRef(recordID: setup.record.id, chatID: "chat-1")])
    #expect(await setup.host.subscribes == watches)
    #expect(await setup.answers().isEmpty)
    var child = try #require(model.hosts.first?.work.chats.first)
    child.parentChatID = "missing parent"
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = child })
    await phoneEventually("the child has a different identity") { model.hosts.first?.work.chats.first?.parentChatID == child.parentChatID }
    #expect(NeedsYouSteps.current(in: model) == nil)
    open()
    #expect(opened.count == 1)
    await model.stop()
    #expect(NeedsYouSteps.current(in: model) == nil)
}
