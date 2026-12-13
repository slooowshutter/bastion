import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private let a3561Result = BNDataResult.with {
    $0.columns = ["rank", "password", "note"].map { name in .with { $0.name = name } }
    $0.rows = ["first", "excluded", "last"].map { name in
        .with {
            $0.cells = [.with { $0.text = name }, .with { $0.text = "private field" },
                        .with { $0.text = name == "first" ? "short" : "postgres://example.invalid"; $0.cut = name == "first" }]
        }
    }
    $0.notice = "internal notice"
    $0.tag = "internal tag"
    $0.more = true
}

@MainActor private final class A3561Scene {
    let dock: FixtureDock
    let host = A923Host()
    let spy = DataRequests()
    var chat: ChatController { dock.chat }
    var data: DataModel { spy.model }
    var chips: [ComposerAttachment] { chat.pane.composer.model.attachments }
    var uploads: [BNUploadAttachment] {
        get async { await host.commands.compactMap { if case .uploadAttachment(let part) = $0.command.body { part } else { nil } } }
    }

    init() throws { dock = try FixtureDock.chat() }

    func run(explicitSends: Int = 0, _ body: @MainActor (A3561Scene) async throws -> Void) async throws {
        await host.set { command in
            if case .sendPrompt(let prompt) = command.body {
                return .prompt(.with { $0.promptID = prompt.promptID; $0.state = .accepted })
            }
            guard case .uploadAttachment(let part) = command.body else { return nil }
            return .upload(.with {
                $0.received = part.offset + UInt64(part.data.count)
                $0.complete = part.last
                if part.last { $0.path = ".context/attachments/\(part.uploadID)/\(part.name)" }
            })
        }
        let link = try await a923Connect(host)
        do {
            let shown = try #require(chat.shown)
            var hosts = chat.hosts()
            let i = try #require(hosts.firstIndex { $0.chip.id == shown.hostID })
            hosts[i].work.agents = [.with { $0.agentID = "fixture"; $0.kind = .codex; $0.name = "Review" }]
            hosts[i].work.chats = [.with {
                $0.workspaceID = shown.workspaceID
                $0.chatID = shown.chatID
                $0.title = "Scores"
                $0.agent = "fixture"
                $0.model = "current"
                $0.state = .idle
            }]
            let active = hosts
            chat.hosts = { active }
            chat.sampleState = { _ in nil }
            dock.connect(link)
            try #require(chat.dataTarget() != nil)
            chat.setDraft("Existing draft", of: shown.chatID)
            data.hostID = shown.hostID
            data.workspaceID = shown.workspaceID
            data.connections = DataSample.connections
            data.attachmentChat = { [weak chat] in chat }
            try await spy.opened()
            data.rows = a3561Result
            data.selectCell(row: 2, column: 0)
            data.selectCell(row: 0, column: 0, mode: .toggle)
            spy.bodies.removeAll()
            try await body(self)
            var sent = 0
            for received in await host.commands {
                switch received.command.body {
                case .sendPrompt: sent += 1
                case .runDataQuery, .createChat: Issue.record("Unexpected command during attachment")
                default: break
                }
            }
            #expect(sent == explicitSends)
        } catch {
            await link.stop()
            throw error
        }
        await link.stop()
    }

    func expectRefusal(_ error: DataAgentError, _ operation: () async throws -> Void) async throws {
        do {
            try await operation()
            Issue.record("Unexpected consent")
        } catch let actual as DataAgentError {
            #expect(actual == error)
        }
    }

    func changeHost(_ change: (inout WorkHost) -> Void) throws {
        var hosts = chat.hosts()
        let i = try #require(hosts.firstIndex { $0.chip.id == chat.shown?.hostID })
        change(&hosts[i])
        let updated = hosts
        chat.hosts = { updated }
    }

    func ready() async throws {
        try await a923Until("a removable ready chip") {
            if case .ready = self.chips.first?.state { true } else { false }
        }
    }
}

@MainActor
private func a3561View(_ proposal: DataAgentProposal, press action: String) throws {
    let app: NSObject = NSApplication.shared
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: true), with: key)
    defer { _ = app.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: before), with: key) }
    var pressed = ""
    let preview = DataAgentPreview(proposal: proposal, confirm: { pressed = "confirm" }, cancel: {
        pressed = "cancel"
        proposal.cancel()
    })
    let root = NSHostingView(rootView: preview.background(DataLook.work))
    let owner = host(root, size: NSSize(width: 520, height: 420))
    defer { owner.close() }
    root.layoutSubtreeIfNeeded()
    var nodes: [String: AnyObject] = [:]
    var seen = Set<ObjectIdentifier>()
    var stack: [AnyObject] = [root]
    while let item = stack.popLast() {
        guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
        if let id = item.accessibilityIdentifier?() { nodes[id] = item }
        stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
    }
    func words(_ id: String) -> String {
        guard let node = nodes["data.agent.\(id)"] else { return "" }
        let value: (() -> Any?)? = node.accessibilityValue
        return value?() as? String ?? node.accessibilityLabel?() ?? ""
    }
    let destination = words("destination")
    #expect(destination.contains(proposal.target.title) && destination.contains(proposal.target.machine))
    #expect(words("warning").contains("provider"))
    #expect(words("contents") == proposal.file.text)
    if action == "confirm" {
        Attachment.record(try Snapshotter.png(of: root, size: root.frame.size, scale: 1), named: "a3561-approval.png")
    }
    try #require(nodes["data.agent.\(action)"]?.accessibilityPerformPress?() == true)
    try #require(pressed == action)
}

@MainActor @Test func a3561_renderSelectedRowsConfirmOnceAndRemoveWithoutSending() async throws {
    try await A3561Scene().run { app in
        let draft = try await DataAgentProposal.prepare(app.data)
        let expected = #"""
            | rank | password | note |
            | --- | --- | --- |
            | first | \[omitted\] | short… |
            | last | \[omitted\] | \[omitted\] |
            """#
        #expect(draft.file.text == expected)
        for word in ["2 of 3", "shortened", "masked", "More rows excluded"] { #expect(draft.file.disclosure.contains(word)) }
        try a3561View(draft, press: "confirm")
        #expect(await app.uploads.isEmpty)
        try await draft.confirm(from: app.data)
        try await app.ready()
        try await app.expectRefusal(.changed) { try await draft.confirm(from: app.data) }
        let again = try await DataAgentProposal.prepare(app.data)
        try await app.expectRefusal(.duplicate) { try await again.confirm(from: app.data) }
        let parts = await app.uploads
        try #require(parts.count == 1)
        #expect(parts[0].workspaceID == draft.target.chat.workspaceID)
        #expect(parts[0].data == Data(expected.utf8) && parts[0].name == "selected-rows.md")
        let chip = try #require(app.chips.first)
        #expect(chip.name == draft.file.label && chip.bytes == parts[0].totalBytes)
        #expect(chip.state == .ready(path: ".context/attachments/\(parts[0].uploadID)/selected-rows.md"))
        app.chat.send(.removeAttachment(chip.id))
        #expect(app.chips.isEmpty && app.chat.draft(of: draft.target.chat.chatID) == "Existing draft")
        #expect(app.spy.bodies.isEmpty)
    }
}

@MainActor @Test func a3561_onlyAnExplicitComposerSendIncludesTheApprovedFileAndDraft() async throws {
    try await A3561Scene().run(explicitSends: 1) { app in
        let approved = try await DataAgentProposal.prepare(app.data)
        try await approved.confirm(from: app.data)
        try await app.ready()
        let part = try #require(await app.uploads.first)
        @MainActor func sent() async -> [BNSendPrompt] {
            await app.host.commands.compactMap { if case .sendPrompt(let send) = $0.command.body { send } else { nil } }
        }
        #expect(await sent().isEmpty)
        app.dock.root.layoutSubtreeIfNeeded()
        try #require(press(app.dock.root, ComposerID.send))
        try await a923Until("the explicit composer prompt") { await sent().count == 1 }
        let prompt = try #require(await sent().first)
        #expect(prompt.chatID == approved.target.chat.chatID)
        try #require(prompt.blocks.count == 2)
        #expect(prompt.blocks[0].text == "Existing draft")
        #expect(prompt.blocks[1].attachment.path == ".context/attachments/\(part.uploadID)/selected-rows.md")
        #expect(prompt.blocks[1].attachment.mediaType == part.mediaType)
        #expect(app.chips.isEmpty)
    }
}

@MainActor @Test func a3561_cancelAndChangedSelectionDiscardApproval() async throws {
    try await A3561Scene().run { app in
        let cancelled = try await DataAgentProposal.prepare(app.data)
        try a3561View(cancelled, press: "cancel")
        try await app.expectRefusal(.changed) { try await cancelled.confirm(from: app.data) }
        let stale = try await DataAgentProposal.prepare(app.data)
        app.data.selectCell(row: 1, column: 0)
        try await app.expectRefusal(.changed) { try await stale.confirm(from: app.data) }
        app.data.selectCell(row: 1, column: 0, mode: .toggle)
        try await app.expectRefusal(.rows) { _ = try await DataAgentProposal.prepare(app.data) }
        #expect(await app.uploads.isEmpty)
        #expect(app.chips.isEmpty)
    }
}

@MainActor @Test func a3561_actualDockRequiresTheVisibleDataPanelAndSameReadyLink() async throws {
    try await A3561Scene().run { app in
        let link = try #require(app.chat.connection(Fixture.workHostID))
        let source = DataSample.local
        await app.host.set { command in
            guard case .listDataConnections = command.body else { return nil }
            return .dataConnections(.with { $0.connections = [source] })
        }
        let owner = DockWindowController(title: "Data", branch: "", workspaceID: "", panels: [],
                                         layout: .standard(left: [], middle: [], right: [], bottom: []), style: app.dock.style)
        defer { owner.close() }
        owner.work = app.dock.work
        owner.chat = app.chat
        app.dock.review.isReady = { _ in true }
        app.dock.review.connection = { _ in link }
        owner.review = app.dock.review
        owner.attachData(sample: false)
        let data = try #require(owner.data)
        try await a923Until("the live workspace discovery") { data.model.connections == [source] }
        #expect(data.model.attachmentChat() == nil)
        data.open()
        #expect(data.model.attachmentChat() === app.chat)
        app.chat.connection = { _ in nil }
        #expect(data.model.attachmentChat() == nil)
        #expect(await app.uploads.isEmpty)
    }
}

@MainActor @Test func a3561_changedMachineChatModelAgentProviderAccountOrWorkspaceNeverUpload() async throws {
    try await A3561Scene().run { app in
        let original = app.chat.hosts
        for mutate: (inout WorkHost) -> Void in [
            { $0.chip.name = "Another machine" }, { $0.chip.id = "different" },
            { $0.work.chats[0].workspaceID = "another" }, { $0.work.chats[0].chatID = "other" },
            { $0.work.chats[0].model = "replacement" }, { $0.work.chats[0].agent = "other" },
            { $0.work.agents[0].modelProvider.provider = "different" }, { $0.work.chats[0].account = "b" },
            { $0.work.chats[0].state = .running }, { $0.work.agents = [] }, { $0.work.chats = $0.work.chats + $0.work.chats }
        ] {
            let ready = try await DataAgentProposal.prepare(app.data)
            try app.changeHost(mutate)
            try await app.expectRefusal(.changed) { try await ready.confirm(from: app.data) }
            app.chat.hosts = original
        }
        let expired = try await DataAgentProposal.prepare(app.data)
        app.chat.isReady = { _ in false }
        try await app.expectRefusal(.changed) { try await expired.confirm(from: app.data) }
        try await app.expectRefusal(.destination) { _ = try await DataAgentProposal.prepare(app.data) }
        #expect(await app.uploads.isEmpty)
    }
}

@MainActor @Test func a3561_productionUnknownAndOfflineAreWithheldEvenOnAReportedLocalDatabase() async throws {
    try await A3561Scene().run { app in
        var unknown = DataSample.local
        unknown.tag = .unspecified
        var ambiguous = DataSample.local
        ambiguous.sources = DataSample.production.sources
        for source in [DataSample.production, ambiguous, unknown] {
            app.data.connections = [source]
            app.data.open(source.connectionID)
            try await app.spy.settled()
            try await app.expectRefusal(source.tag == .unspecified ? .source : .production) {
                _ = try await DataAgentProposal.prepare(app.data)
            }
        }
        #expect(await app.uploads.isEmpty)
    }
}

@MainActor @Test func a3561_currentConsoleAndSQLiteStructureOnlyCarryTheDisplayedContent() async throws {
    try await A3561Scene().run { app in
        let model = app.data
        model.show(.console)
        model.sql = "select private_editor"
        model.consoleStatement = DataStatement(model.sql, selection: NSRange(location: 0, length: 0))
        model.console = a3561Result
        let stale = try await DataAgentProposal.prepare(model)
        #expect(stale.file.text.contains("excluded") && !stale.file.text.contains("private_editor"))
        model.sql += " "
        try await app.expectRefusal(.changed) { try await stale.confirm(from: model) }
        try await app.expectRefusal(.changed) { _ = try await DataAgentProposal.prepare(model) }
        model.sql.removeLast()
        let current = try await DataAgentProposal.prepare(model)
        try await current.confirm(from: model)
        try await app.ready()
        let first = try #require(await app.uploads.first)
        #expect(first.name == "query-result.md" && first.data == Data(current.file.text.utf8))
        #expect(app.spy.bodies.isEmpty)
        let chip = try #require(app.chips.first)
        app.chat.send(.removeAttachment(chip.id))

        model.open(DataSample.sqlite.connectionID)
        try await app.spy.settled()
        model.showTable(namespace: "main", name: "activities")
        try await app.spy.settled()
        model.show(.structure)
        try await app.spy.settled()
        app.spy.bodies.removeAll()
        let ddl = try #require(model.currentStructure?.definition)
        let preview = try await DataAgentProposal.prepare(model)
        #expect(preview.file.text == ddl)
        try await preview.confirm(from: model)
        try await app.ready()
        let last = try #require(await app.uploads.last)
        #expect(last.name == "definition.sql" && last.data == Data(ddl.utf8))
        #expect(app.spy.bodies.isEmpty)
    }
}

@Test func a3561_definitionsAndMarkdownRespectPrivacyShapeAndBounds() throws {
    for unsafe in ["", "SELECT 1", "CREATE TABLE t(", "CREATE TABLE t(a TEXT DEFAULT 'constant')",
                   "CREATE TABLE t(a INT); SELECT 1", "CREATE VIEW v AS SELECT 1 /* comment */"] {
        #expect(throws: DataAgentError.definition) {
            try DataAgentFile(definition: unsafe, kind: unsafe.contains("VIEW") ? .view : .table)
        }
    }
    let view = "CREATE VIEW v AS SELECT a FROM t"
    #expect(try DataAgentFile(definition: view, kind: .view).text == view)
    #expect(throws: DataAgentError.rows) { try DataAgentFile(result: a3561Result, selected: [4]) }
    var large = a3561Result
    large.rows = Array(repeating: a3561Result.rows[0], count: Limits.dataQueryRowsMax + 1)
    #expect(throws: DataAgentError.invalid) { try DataAgentFile(result: large, selected: nil) }
    var malformed = a3561Result
    malformed.rows[0].cells.removeLast()
    #expect(throws: DataExport.Failure.invalidResult) { try DataAgentFile(result: malformed, selected: nil) }
}

@MainActor @Test func a3561_providerChangeAfterApprovalBlocksLaterSendAndRestoresTheDraft() async throws {
    try await A3561Scene().run { app in
        let ready = try await DataAgentProposal.prepare(app.data)
        try await ready.confirm(from: app.data)
        try await app.ready()
        try app.changeHost { $0.work.agents[0].modelProvider.provider = "different" }
        app.chat.send(.send("Existing draft"))
        app.chat.send(.draftChanged(""))
        try await a923Until("the consent refusal restores the draft") {
            app.chat.draft(of: ready.target.chat.chatID) == "Existing draft" && app.chips.count == 1
        }
        #expect(await app.uploads.count == 1)
    }
}

@MainActor @Test func a3561_rejectedModelPickAllowsFreshPreviewButInvalidatesThePreviousOne() async throws {
    try await A3561Scene().run { app in
        let old = try await DataAgentProposal.prepare(app.data)
        let chat = old.target.chat
        let rejectedFirst = app.chat.dataModelPick("one", in: chat)
        let rejectedSecond = app.chat.dataModelPick("two", in: chat)
        rejectedFirst()
        #expect(app.chat.dataTarget() == nil)
        rejectedSecond()
        let fresh = try await DataAgentProposal.prepare(app.data)
        #expect(fresh.target != old.target)
        try await app.expectRefusal(.changed) { try await old.confirm(from: app.data) }
        #expect(await app.uploads.isEmpty)
    }
}

@MainActor @Test func a3561_malformedAcknowledgementLeavesOnlyARemovableFailedChip() async throws {
    try await A3561Scene().run { app in
        await app.host.set { command in
            guard case .uploadAttachment(let part) = command.body else { return nil }
            return .upload(.with { $0.path = "unrelated"; $0.complete = true; $0.received = part.totalBytes })
        }
        let ready = try await DataAgentProposal.prepare(app.data)
        try await ready.confirm(from: app.data)
        try await a923Until("the unrelated receipt is refused") {
            if case .failed = app.chips.first?.state { true } else { false }
        }
        let chip = try #require(app.chips.first)
        app.chat.send(.removeAttachment(chip.id))
        #expect(app.chips.isEmpty && app.chat.draft(of: ready.target.chat.chatID) == "Existing draft")
    }
}

@MainActor @Test func a3561_removalOrRetargetingBetweenChunksPreventsTheRestOfTheUpload() async throws {
    for remove in [false, true] {
        try await A3561Scene().run { app in
            await app.host.hold { if case .uploadAttachment = $0.body { true } else { false } }
            var result = BNDataResult()
            result.columns = [.with { $0.name = "note" }]
            let value = String(repeating: "a", count: Limits.dataCellMaxBytes)
            let count = Limits.uploadChunkMaxBytes / Limits.dataCellMaxBytes + 1
            result.rows = Array(repeating: .with { $0.cells = [.with { $0.text = value }] }, count: count)
            app.data.rows = result
            app.data.selectCell(row: 0, column: 0)
            app.data.selectCell(row: count - 1, column: 0, mode: .range)
            let ready = try await DataAgentProposal.prepare(app.data)
            try #require(ready.file.text.utf8.count > Limits.uploadChunkMaxBytes)
            try await ready.confirm(from: app.data)
            try await a923Until("first upload chunk") { await app.uploads.count == 1 }
            let chip = try #require(app.chips.first)
            if remove {
                app.chat.send(.removeAttachment(chip.id))
            } else {
                try app.changeHost { $0.work.chats[0].model = "replacement" }
            }
            await app.host.release()
            if !remove {
                try await a923Until("the upload stopped after a change of model") {
                    if case .failed = app.chips.first?.state { true } else { false }
                }
            } else {
                #expect(app.chips.isEmpty)
            }
            #expect(await app.uploads.count == 1)
        }
    }
}
