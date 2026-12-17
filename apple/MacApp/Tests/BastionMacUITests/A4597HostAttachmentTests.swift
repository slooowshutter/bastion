import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor
private final class A4597Scene {
    let dock: FixtureDock
    let source = A923Host()
    let destination = A923Host()
    let firstID: String
    let secondID = "second-mac"
    let record: BNChat
    var chat: ChatController { dock.chat }
    var chips: [ComposerAttachment] { chat.pane.composer.model.attachments }

    init() throws {
        let window = try FixtureDock.chat()
        let shown = try #require(window.chat.shown)
        dock = window
        firstID = shown.hostID
        record = .with {
            $0.workspaceID = shown.workspaceID
            $0.chatID = shown.chatID
            $0.title = "Scores"
            $0.agent = "fixture"
            $0.model = "current"
            $0.state = .idle
            $0.createdMs = 31
            $0.nativeSessionID = "run"
        }
        var a = try #require(chat.hosts().first { $0.chip.id == shown.hostID })
        a.work.agents = [.with { $0.agentID = "fixture"; $0.kind = .codex; $0.name = "Review" }]
        a.work.chats = [record]
        var b = a
        b.chip.id = secondID
        b.chip.name = "Other Mac"
        b.chip.shortName = "Other"
        let hosts = [a, b]
        chat.hosts = { hosts }
        chat.sampleState = { _ in nil }
        chat.changed = {}
    }

    func run(_ check: @MainActor (A4597Scene) async throws -> Void) async throws {
        for host in [source, destination] {
            await host.set { command in
                switch command.body {
                case .sendPrompt(let prompt):
                    return .prompt(.with { $0.promptID = prompt.promptID; $0.state = .accepted })
                case .uploadAttachment(let part):
                    return .upload(.with {
                        $0.received = part.offset + UInt64(part.data.count)
                        $0.complete = part.last
                        if part.last { $0.path = ".context/attachments/\(part.uploadID)/\(part.name)" }
                    })
                default: return nil
                }
            }
        }
        let a = try await a923Connect(source)
        let b = try await a923Connect(destination)
        chat.connection = { [firstID, secondID] id in id == firstID ? a : id == secondID ? b : nil }
        do {
            try show(firstID)
            try await check(self)
        } catch {
            await source.release()
            await destination.release()
            await a.stop()
            await b.stop()
            throw error
        }
        await a.stop()
        await b.stop()
    }

    func show(_ id: String) throws {
        var current = try #require(chat.selection())
        current.hostID = id
        chat.selection = { [current] in current }
        chat.show(record.chatID, inWorkspace: record.workspaceID)
        chat.follow()
        chat.receive(.reset(chatID: record.chatID, .with { $0.chat = record }), from: id)
        chat.render()
        try #require(chat.frontSlot?.chat.hostID == id)
    }

    func approve() async throws {
        let spy = DataRequests()
        let data = spy.model
        data.hostID = try #require(chat.shown?.hostID)
        data.workspaceID = record.workspaceID
        data.connections = DataSample.connections
        data.attachmentChat = { [weak chat] in chat }
        try await spy.opened()
        data.rows = .with {
            $0.columns = [.with { $0.name = "name" }]
            $0.rows = [.with { $0.cells = [.with { $0.text = "score" }] }]
        }
        data.selectCell(row: 0, column: 0)
        let proposal = try await DataAgentProposal.prepare(data)
        let count = chips.count
        try await proposal.confirm(from: data)
        try await ready(count + 1)
        #expect(data.selectedRows.count == 1)
    }

    func ready(_ count: Int) async throws {
        try await a923Until("the current Mac's uploads") {
            self.chips.count == count && self.chips.allSatisfy { if case .ready = $0.state { true } else { false } }
        }
    }

    func uploads(_ host: A923Host) async -> [BNUploadAttachment] {
        await host.commands.compactMap { if case .uploadAttachment(let part) = $0.command.body { part } else { nil } }
    }

    func prompts(_ host: A923Host) async -> [BNSendPrompt] {
        await host.commands.compactMap { if case .sendPrompt(let sent) = $0.command.body { sent } else { nil } }
    }
}

@MainActor @Test func a4597_retainedControlsAndDelayedUploadStayWithTheirMac() async throws {
    try await A4597Scene().run { app in
        let chat = app.chat
        try await app.approve()
        chat.send(.draftChanged("Shared text"))
        let oldPane = chat.pane
        let action = try #require(oldPane.composer.onAction)
        let drop = try #require(oldPane.onDrop)
        let attach = try #require(find(oldPane, ComposerID.attach) as? NSButton)
        let send = try #require(find(oldPane, ComposerID.send) as? NSButton)
        var picker: (@MainActor ([URL]) -> Void)?
        var requests = 0
        chat.chooseFiles = { requests += 1; picker = $0 }
        action(.attach)
        let result = try #require(picker)
        await app.source.hold { if case .uploadAttachment = $0.body { true } else { false } }
        action(.paste([.image(Data([1]), mediaType: "image/png")]))
        try await a923Until("the first Mac's held image") { await app.uploads(app.source).count == 2 }
        let sourceIDs = app.chips.map(\.id)
        try #require(sourceIDs.count == 2)
        try app.show(app.secondID)
        #expect(chat.pane === oldPane)
        #expect(chat.pane.composer.model.draft == "Shared text")
        #expect(app.chips.isEmpty)
        try await app.approve()
        chat.send(.paste([.image(Data([2]), mediaType: "image/png")]))
        try await app.ready(2)
        let other = app.chips
        #expect(other.last?.name == "Pasted image.png")
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(BastionID.make())
        try Data([3]).write(to: file)
        defer {
            do { try FileManager.default.removeItem(at: file) }
            catch { Issue.record("Could not remove attachment fixture: \(error)") }
        }
        attach.performClick(nil)
        send.performClick(nil)
        action(.send("old"))
        action(.paste([.file(file)]))
        action(.removeAttachment(other[0].id))
        result([file])
        drop([file])
        chat.send(.removeAttachment(sourceIDs[0]))
        #expect(requests == 1)
        #expect(app.chips == other)
        chat.send(.removeAttachment(other[1].id))
        await app.source.release()
        try app.show(app.firstID)
        try await app.ready(2)
        #expect(app.chips.map(\.id) == sourceIDs)
        result([file])
        drop([file])
        #expect(app.chips.map(\.id) == sourceIDs)
        try app.show(app.secondID)
        #expect(app.chips == [other[0]])
        chat.receive(BNHostMessage.with { $0.hostEvent.chatRemoved.id = app.record.chatID }, from: app.firstID)
        try app.show(app.firstID)
        #expect(app.chips.isEmpty)
        #expect(chat.pane.composer.model.draft == "Shared text")
        try await app.approve()
        try app.show(app.secondID)
        #expect(app.chips == [other[0]])
        #expect(await app.uploads(app.source).count == 3)
        #expect(await app.uploads(app.destination).count == 2)
        #expect(await app.prompts(app.source).isEmpty)
        #expect(await app.prompts(app.destination).isEmpty)
    }
}

@MainActor @Test func a4597_refusalRestoresOnlySourceAndRetrySendsOnlyItsFiles() async throws {
    try await A4597Scene().run { app in
        let chat = app.chat
        try await app.approve()
        chat.send(.paste([.image(Data([4]), mediaType: "image/png")]))
        try await app.ready(2)
        let original = app.chips
        await app.source.hold { if case .sendPrompt = $0.body { true } else { false } }
        chat.send(.send("First"))
        try await a923Until("the first prompt") { await app.prompts(app.source).count == 1 }
        try app.show(app.secondID)
        #expect(app.chips.isEmpty)
        chat.send(.draftChanged("Second"))
        chat.send(.paste([.image(Data([5]), mediaType: "image/png")]))
        try await app.ready(1)
        let other = app.chips
        await app.source.set { _ in .error(.with { $0.code = .failedPrecondition; $0.message = "Refused" }) }
        await app.source.release()
        try await a923Until("the shared words to return") { chat.draft(of: app.record.chatID) == "First\n\nSecond" }
        chat.render()
        #expect(app.chips == other)
        try app.show(app.firstID)
        #expect(app.chips == original)
        await app.source.set { command in
            guard case .sendPrompt(let prompt) = command.body else { return nil }
            return .prompt(.with { $0.promptID = prompt.promptID; $0.state = .accepted })
        }
        chat.send(.send("Retry"))
        try await a923Until("the retried prompt") { await app.prompts(app.source).count == 2 }
        let prompts = await app.prompts(app.source)
        let paths: [String] = original.compactMap { if case .ready(let path) = $0.state { path } else { nil } }
        for prompt in prompts {
            #expect(prompt.blocks.dropFirst().map { $0.attachment.path } == paths)
        }
        try app.show(app.secondID)
        #expect(app.chips == other)
        chat.send(.send(""))
        try await a923Until("the file alone") { await app.prompts(app.destination).count == 1 }
        let sent = try #require(await app.prompts(app.destination).first)
        try #require(sent.blocks.count == 1)
        #expect(other.first?.state == .ready(path: sent.blocks[0].attachment.path))
        #expect(!paths.contains(sent.blocks[0].attachment.path))
        #expect(await app.uploads(app.source).count == 2)
        #expect(await app.uploads(app.destination).count == 1)
    }
}

@MainActor @Test func a4597_removedCopyCannotRegainFilesFromLateReply() async throws {
    try await A4597Scene().run { app in
        let chat = app.chat
        try await app.approve()
        await app.source.hold { if case .sendPrompt = $0.body { true } else { false } }
        chat.send(.send("Keep words"))
        try await a923Until("the held prompt") { await app.prompts(app.source).count == 1 }
        try app.show(app.secondID)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(BastionID.make())
        try Data([6]).write(to: file)
        defer {
            do { try FileManager.default.removeItem(at: file) }
            catch { Issue.record("Could not remove drop fixture: \(error)") }
        }
        chat.pane.onDrop?([file])
        try await app.ready(1)
        let other = app.chips
        chat.receive(BNHostMessage.with { $0.resumeReset.host.snapshot.chats = [] }, from: app.firstID)
        await app.source.set { _ in .error(.with { $0.code = .failedPrecondition; $0.message = "Refused" }) }
        await app.source.release()
        try await a923Until("the failed reply") { chat.draft(of: app.record.chatID) == "Keep words" }
        #expect(app.chips == other)
        try app.show(app.firstID)
        #expect(app.chips.isEmpty)
        try app.show(app.secondID)
        #expect(app.chips == other)
        #expect(await app.uploads(app.destination).map(\.data) == [Data([6])])
        #expect(await app.prompts(app.destination).isEmpty)
    }
}
