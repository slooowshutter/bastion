import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor
private final class A4571Scene {
    let dock: FixtureDock
    let host = A923Host()
    var chat: ChatController { dock.chat }
    var drafts: [ComposerAttachment] { chat.pane.composer.model.attachments }

    init() throws { dock = try FixtureDock.chat() }

    func run(text: String = "", mixed: Bool = false, _ check: @MainActor (A4571Scene, BNSendPrompt) async throws -> Void) async throws {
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
        await host.hold { if case .sendPrompt = $0.body { true } else { false } }
        let link = try await a923Connect(host)
        do {
            let shown = try #require(chat.shown)
            var hosts = chat.hosts()
            let index = try #require(hosts.firstIndex { $0.chip.id == shown.hostID })
            let record = BNChat.with {
                $0.workspaceID = shown.workspaceID
                $0.chatID = shown.chatID
                $0.title = "Scores"
                $0.agent = "fixture"
                $0.model = "current"
                $0.state = .idle
                $0.createdMs = 31
                $0.nativeSessionID = "run"
            }
            hosts[index].work.agents = [.with { $0.agentID = "fixture"; $0.kind = .codex; $0.name = "Review" }]
            hosts[index].work.chats = [record]
            let active = hosts
            chat.hosts = { active }
            chat.sampleState = { _ in nil }
            dock.connect(link)
            chat.receive(.reset(chatID: shown.chatID, .with { $0.chat = record }), from: shown.hostID)
            chat.render()
            chat.setDraft(text, of: shown.chatID)

            let spy = DataRequests()
            let data = spy.model
            data.hostID = shown.hostID
            data.workspaceID = shown.workspaceID
            data.connections = DataSample.connections
            data.attachmentChat = { [weak chat] in chat }
            try await spy.opened()
            data.rows = .with {
                $0.columns = [.with { $0.name = "private-column" }]
                $0.rows = [.with { $0.cells = [.with { $0.text = "private-value" }] }]
                $0.notice = "private-notice"
            }
            data.selectCell(row: 0, column: 0)
            spy.bodies.removeAll()
            let before = await host.commands.count
            let approved = try await DataAgentProposal.prepare(data)
            try await approved.confirm(from: data)
            try await ready(1)
            if mixed {
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                defer {
                    do { try FileManager.default.removeItem(at: folder) }
                    catch { Issue.record("Could not remove the temporary file: \(error)") }
                }
                let ordinary = folder.appendingPathComponent(approved.file.name)
                try Data("ordinary".utf8).write(to: ordinary)
                chat.attach(files: [ordinary])
                try await ready(2)
            }
            dock.root.layoutSubtreeIfNeeded()
            try #require(press(dock.root, ComposerID.send))
            try await a923Until("the explicit send") { await self.prompt != nil }
            let sent = try #require(await prompt)
            try await check(self, sent)
            #expect(spy.bodies.isEmpty)
            let commands = await host.commands.dropFirst(before)
            for entry in commands {
                switch entry.command.body {
                case .uploadAttachment, .sendPrompt: break
                case .some(let body):
                    let name = Mirror(reflecting: body).children.first?.label ?? "unknown"
                    Issue.record("Unexpected command during attachment: \(name)")
                case nil: Issue.record("Missing command body")
                }
            }
            let uploads: [BNUploadAttachment] = commands.compactMap { if case .uploadAttachment(let part) = $0.command.body { part } else { nil } }
            try #require(uploads.count == (mixed ? 2 : 1))
            #expect(commands.count == uploads.count + 1)
            #expect(uploads[0].data == Data(approved.file.text.utf8))
            let attachments = sent.blocks.filter { if case .attachment = $0.block { true } else { false } }
            try #require(attachments.count == uploads.count)
            for (block, part) in zip(attachments, uploads) {
                #expect(block.attachment.path == ".context/attachments/\(part.uploadID)/\(part.name)")
                #expect(block.attachment.mediaType == part.mediaType)
            }
        } catch {
            await host.release()
            await link.stop()
            throw error
        }
        await link.stop()
    }

    private var prompt: BNSendPrompt? {
        get async {
            for command in await host.commands {
                if case .sendPrompt(let prompt) = command.command.body { return prompt }
            }
            return nil
        }
    }

    private func ready(_ count: Int) async throws {
        try await a923Until("each file to upload") {
            self.drafts.count == count && self.drafts.allSatisfy { if case .ready = $0.state { true } else { false } }
        }
    }

    func publish(_ prompt: BNSendPrompt, sequence: UInt64 = 1) throws {
        let shown = try #require(chat.shown)
        chat.receive(.event(chatID: shown.chatID, .with {
            $0.seq = sequence
            $0.tsMs = 51
            $0.turnID = "turn"
            $0.itemID = "prompt-" + prompt.promptID
            $0.itemCompleted.item = .with {
                $0.kind = .userMessage
                $0.itemID = "prompt-" + prompt.promptID
                $0.blocks = prompt.blocks
            }
        }), from: shown.hostID)
    }

    var cells: [NSView] {
        let list = chat.pane.list
        list.applyPending()
        list.layoutSubtreeIfNeeded()
        let table = list.tableView
        return (0..<table.numberOfRows).compactMap { table.view(atColumn: 0, row: $0, makeIfNecessary: true) }
    }

    var chips: [NSView] { cells.compactMap { find($0, "chat.data.chip") } }

    func confirmed() async throws -> NSView {
        await host.release()
        try await a923Until("one approved chip") { self.chips.count == 1 }
        return try #require(chips.first)
    }
}

@MainActor @Test func a4571_onlyApprovedChipMovesAboveTextAndOrdinarySameNameStaysBelow() async throws {
    try await A4571Scene().run(text: "Compare these", mixed: true) { app, sent in
        try #require(sent.blocks.count == 3)
        #expect(sent.blocks[0].text == "Compare these")
        try app.publish(sent)
        #expect(app.chips.isEmpty)
        let chip = try await app.confirmed()
        let bubble = try #require(chip.superview)
        #expect(shownText(chip) == "Selection · 1 row")
        #expect(chip.accessibilityLabel() == chip.toolTip)
        #expect(chip.toolTip?.contains("1 of 1 displayed rows.") == true)
        #expect(chip.toolTip?.contains("private") == false)
        #expect(!shownText(bubble).contains("private"))
        #expect(!chip.subviews.contains { $0 is NSButton })
        let text = try #require(bubble.subviews.first { shownText($0) == "Compare these" })
        let files = try #require(bubble.subviews.first { shownText($0) == "selected-rows.md" })
        let ordinary = try #require(files.subviews.first)
        #expect(chip.frame.maxY <= text.frame.minY)
        #expect(text.frame.maxY <= ordinary.convert(ordinary.bounds, to: bubble).minY)
        app.chat.isReady = { _ in false }
        app.chat.render()
        #expect(app.chips.isEmpty)
        #expect(app.cells.contains { shownText($0).contains("selected-rows.md") })
        app.chat.isReady = { _ in true }
        app.chat.render()
        #expect(app.chips.isEmpty)
    }
}

@MainActor @Test func a4571_fileAloneBelongsToOnePromptAndDoesNotSurviveReplay() async throws {
    try await A4571Scene().run { app, sent in
        try #require(sent.blocks.count == 1)
        var another = sent
        another.promptID = "another"
        try app.publish(another)
        try app.publish(sent, sequence: 2)
        let chip = try await app.confirmed()
        #expect(shownText(chip.superview) == "Selection · 1 row")
        #expect(app.cells.contains { shownText($0).contains("selected-rows.md") })
        let chat = app.chat
        let shown = try #require(chat.shown)
        let record = try #require(chat.record(of: shown))
        chat.receive(.reset(chatID: shown.chatID, .with { $0.chat = record }), from: shown.hostID)
        try app.publish(sent)
        #expect(app.chips.isEmpty)
        #expect(app.cells.contains { shownText($0).contains("selected-rows.md") })
    }
}

@MainActor @Test func a4571_lateAcknowledgementCannotCrossVisits() async throws {
    try await A4571Scene().run { app, sent in
        let chat = app.chat
        let shown = try #require(chat.shown)
        chat.receive(.catchingUp(chatID: shown.chatID, true), from: shown.hostID)
        chat.receive(.catchingUp(chatID: shown.chatID, false), from: shown.hostID)
        await app.host.release()
        try await a923Until("send acknowledgement") { chat.frontSlot?.model?.state.queue.first?.state == .accepted }
        try app.publish(sent)
        #expect(app.chips.isEmpty)
        #expect(app.cells.contains { shownText($0).contains("selected-rows.md") })
    }
}

@MainActor @Test func a4571_unconfirmedSendRestoresOnlyTheRemovableDraft() async throws {
    try await A4571Scene().run { app, sent in
        await app.host.set { _ in .prompt(.with { $0.promptID = "another"; $0.state = .accepted }) }
        await app.host.release()
        try await a923Until("return of the Data draft") { app.drafts.count == 1 }
        try app.publish(sent)
        #expect(app.chips.isEmpty)
        #expect(app.drafts.first?.dataDisclosure != nil)
        #expect(app.cells.contains { shownText($0).contains("selected-rows.md") })
    }
}

@Test func a4571_duplicatePathWrongMediaAndOrdinaryFilesDoNotQualify() throws {
    let file = try DataAgentFile(definition: "CREATE TABLE scores (rank INT)", kind: .table)
    let upload = BNAttachment.with { $0.path = "folder/" + file.name; $0.mediaType = file.mediaType }
    var draft = ComposerAttachment(id: "data", database: file)
    draft.state = .ready(path: upload.path)
    let chip = try #require(SentDataChip(draft, uploaded: upload))
    var mismatch = upload
    mismatch.mediaType = "text/markdown"
    #expect(SentDataChip(draft, uploaded: mismatch) == nil)
    let ordinary = ComposerAttachment(id: "ordinary", name: file.name, bytes: 0, isImage: false, state: draft.state)
    #expect(SentDataChip(ordinary, uploaded: upload) == nil)
    var item = BNItem.with { $0.kind = .userMessage; $0.blocks = [.with { $0.attachment = upload }] }
    #expect(chip.matches(item))
    item.blocks[0].attachment.path = "elsewhere/" + file.name
    #expect(!chip.matches(item))
    item.blocks[0].attachment = upload
    item.blocks[0].attachment.mediaType = "text/markdown"
    #expect(!chip.matches(item))
    item.blocks[0].attachment = upload
    item.blocks.append(.with { $0.attachment = upload })
    #expect(!chip.matches(item))
}
