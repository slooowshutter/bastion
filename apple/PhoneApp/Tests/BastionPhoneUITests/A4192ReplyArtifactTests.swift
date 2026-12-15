import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

private let a4192Path = ".context/artifacts/Café.html"
private let a4192Text = "Check `\(a4192Path)`."

@MainActor @Test func a4192_onlyDisplayedCompletedRepliesGetPagesAndCopyStillUsesTheWholeReply() throws {
    func item(_ id: String, _ turn: String, _ kind: BNItemKind, _ text: String) -> ChatEntry {
        var value = BNItem()
        value.itemID = id
        value.kind = kind
        value.text = text
        value.synthetic = id == "synthetic"
        var entry = ChatEntry(id: id, turnID: turn, tsMs: 1, body: .item(value))
        entry.isStreaming = id == "streaming"
        return entry
    }
    func end(_ turn: String, _ status: BNTurnStatus) -> ChatEntry {
        var result = ChatTurn()
        result.completed = .with { $0.status = status }
        return ChatEntry(id: "turn-" + turn, turnID: turn, tsMs: 2, body: .turn(result))
    }
    var state = ChatState()
    state.chat.chatID = "live"
    let other = "`.context/artifacts/other.html`"
    state.entries = [
        item("prompt", "one", .userMessage, other),
        item("answer", "one", .assistantText, a4192Text),
        item("notes", "one", .reasoning, other),
        item("synthetic", "one", .assistantText, other),
        item("streaming", "one", .assistantText, other),
        item("ending", "one", .assistantText, "All done."),
        end("one", .completed),
        item("partial", "two", .assistantText, other), end("two", .failed),
        item("running", "three", .assistantText, other)
    ]
    var input = PhoneRoot.ChatBlocksInput(chatID: "live", state: state, machine: .home, answers: [:], failed: [],
                                          timeZone: .current, locale: .current)
    let blocks = PhoneRoot.chatBlocks(of: input)
    #expect(blocks.flatMap(\.artifactPaths) == [a4192Path])
    let entry = try #require(blocks.first { $0.id == "turn-one" })
    let reply = try #require(entry.reply)
    #expect(reply == a4192Text + "\n\nAll done.")
    let page = try #require(PhoneReplyArtifact(entry, index: 0))
    #expect(page.matches(blocks))
    #expect(page.matchesTurn(in: state))
    var changedTurn = state
    changedTurn.entries[1] = item("answer", "one", .assistantText, a4192Text.decomposedStringWithCanonicalMapping)
    #expect(!page.matchesTurn(in: changedTurn))
    #expect(!page.matches(blocks + [entry]))
    var changed = entry
    changed.reply = reply.decomposedStringWithCanonicalMapping
    #expect(!page.matches([changed]))
    changed = entry
    changed.artifactPaths = [a4192Path.decomposedStringWithCanonicalMapping]
    #expect(!page.matches([changed]))
    input.thread = true
    #expect(PhoneRoot.chatBlocks(of: input).flatMap(\.artifactPaths).isEmpty)
    input.thread = false
    input.chatID = "another"
    #expect(PhoneRoot.chatBlocks(of: input).flatMap(\.artifactPaths).isEmpty)
    #if os(macOS)
    var copied: String?
    var selected: String?
    let view = VStack {
        PhoneReplyCopy(reply: reply) { copied = $0 }.accessibilityIdentifier("sample.copy")
        PhoneReplyArtifacts(entry: entry) { selected = $0.path }
    }.frame(width: 284)
    let (window, root) = PhoneSnapshot.laidOutView(of: view, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let nodes = a3012Nodes(root)
    let button = try #require(nodes.first { $0.id == "reply.artifact.turn-one.0" })
    #expect(button.object.accessibilityLabel?()?.contains("Café.html") == true)
    #expect(nodes.first { $0.id == "sample.copy" }?.press() == true)
    #expect(copied == reply && selected == nil)
    #expect(button.press())
    #expect(selected?.utf8.elementsEqual(a4192Path.utf8) == true)
    #endif
}

@MainActor @Test func a4192_selectionNeedsTheOriginalWatchMachineAndExactReplyBeforeAnyFileRequest() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let record = setup.record.id
    let workspace = BastionID.make()
    let chat = BastionID.make()
    var snapshot = phoneSnapshot(workspace: workspace, chat: chat)
    snapshot.projects[0].kind = .git
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].createdMs = 2
    snapshot.chats[0].createdMs = 3
    var reset = phoneSession(chat: chat)
    reset.chat = snapshot.chats[0]
    await setup.host.set(session: reset, for: chat)
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("Current workspace") { model.hosts.first?.work.chats.first?.chatID == chat }
    model.watchChat(chat, on: record)
    func values() -> ChatValues? { PhoneRoot.chatValues(of: model, recordID: record, workspaceID: workspace) }
    func source() -> PhoneArtifacts? {
        guard let values = values(), let calls = PhoneAgentCalls(model, values: values) else { return nil }
        return PhoneArtifacts(model, calls: calls)
    }
    func fileRequests() async -> [BNCommand.OneOf_Body] {
        await setup.host.commands.filter {
            switch $0 {
            case .listFiles, .readFile, .readWorkspaceArtifact, .listSavedArtifacts, .changeSavedArtifact: true
            default: false
            }
        }
    }
    await phoneEventually("Live chat") { source() != nil }
    var answer = BNAgentEvent()
    answer.seq = 1
    answer.turnID = "one"
    answer.itemID = "answer"
    answer.itemCompleted.item.itemID = answer.itemID
    answer.itemCompleted.item.kind = .assistantText
    answer.itemCompleted.item.text = a4192Text
    answer.itemCompleted.item.status = .completed
    try await setup.host.pushSessionEvent(answer, chat: chat)
    await phoneEventually("Unfinished answer") { model.chat?.state.lastSeq == 1 }
    #expect(values()?.blocks.flatMap(\.artifactPaths).isEmpty == true)
    var end = BNAgentEvent()
    end.seq = 2
    end.turnID = answer.turnID
    end.turnCompleted.status = .completed
    try await setup.host.pushSessionEvent(end, chat: chat)
    snapshot.chats[0].lastSeq = end.seq
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = snapshot.chats[0] })
    await phoneEventually("Completed answer") { source() != nil && model.chat?.state.lastSeq == end.seq }
    let active = try #require(source())
    let entry = try #require(values()?.blocks.first { $0.id == "turn-one" })
    let page = try #require(PhoneReplyArtifact(entry, index: 0))
    #expect(await fileRequests().isEmpty)
    var different = entry
    different.reply = "Different answer " + a4192Text
    let changed = try #require(PhoneReplyArtifact(different, index: 0))
    #expect(active.open(changed, from: active.target) == nil)
    let visit = try #require(active.open(page, from: active.target))
    #expect(visit.current(source()))
    #expect(visit.reply?.path.utf8.elementsEqual(a4192Path.utf8) == true)
    #expect(PhoneArtifacts.Visit(source: active).reply == nil)
    #expect(await fileRequests().isEmpty)
    var space = snapshot.workspaces[0]
    space.createdMs += 1
    try await setup.host.pushHostEvent(.with { $0.workspaceUpserted = space })
    await phoneEventually("Replacement with same name") { source()?.workspace.createdMs == space.createdMs }
    let replacement = try #require(source())
    #expect(!visit.current(replacement))
    #expect(replacement.open(page, from: active.target) == nil)
    #expect(active.open(page, from: active.target) == nil)
    let next = try #require(replacement.open(page, from: replacement.target))
    model.modelListsConnection[record, default: 0] += 1
    #expect(!next.current(source()))
    #expect(replacement.open(page, from: replacement.target) == nil)
    model.unwatchChat()
    #expect(source() == nil && !visit.current(source()))
    #expect(await fileRequests().isEmpty)
}
