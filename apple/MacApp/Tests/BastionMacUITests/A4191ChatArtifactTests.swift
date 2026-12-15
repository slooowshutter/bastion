import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private struct A4191Machine: Sendable {
    let source = BastionID.make()
    let other = BastionID.make()
    let chat = BastionID.make()
    let path = ".context/artifacts/Café-workspace-activity-by-project-and-quarter.html"
    let page = Data("<html><body>Overview</body></html>".utf8)
    let lists = Shared<[String]>([])
    let reads = Shared<[BNReadWorkspaceArtifact]>([])

    var snapshot: BNHostSnapshot {
        .with { state in
            let organization = BastionID.make(), project = BastionID.make()
            state.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
            state.projects = [.with {
                $0.projectID = project; $0.organizationID = organization
                $0.name = "Pages"; $0.kind = .folder; $0.createdMs = 10
            }]
            for id in [source, other] {
                state.workspaces.append(.with {
                    $0.projectID = project; $0.workspaceID = id
                    $0.name = "Review"; $0.createdMs = 20; $0.state = .ready
                })
            }
            state.chats = [.with {
                $0.workspaceID = source; $0.chatID = chat; $0.title = "Review a page"
                $0.createdMs = 30; $0.agent = "claude"; $0.state = .idle
            }]
        }
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .listFiles(let request):
            lists.change { $0.append(request.workspaceID) }
            return .files(.with { list in
                for name in [".context/artifacts/Another.html", path] {
                    list.entries.append(.with {
                        $0.path = name; $0.kind = .file; $0.git = .ignored; $0.bytes = UInt64(page.count)
                    })
                }
            })
        case .readWorkspaceArtifact(let request):
            reads.change { $0.append(request) }
            return .file(.with {
                $0.path = request.path; $0.bytes = UInt64(page.count); $0.text = true
                $0.data = page; $0.revision = KeyProofs.fingerprint(page)
            })
        default: return nil
        }
    }

    func state(_ record: BNChat, name: String? = nil, status: BNTurnStatus = .completed, synthetic: Bool = false) -> ChatState {
        var state = ChatState()
        state.chat = record
        var turn = ChatTurn()
        turn.completed = .with { $0.status = status }
        let item = BNItem.with {
            $0.kind = .assistantText; $0.itemID = "report#1"; $0.synthetic = synthetic
            $0.text = "Review `\(name ?? path)`\n\nThe table is on this page."
        }
        state.entries = [
            ChatEntry(id: item.itemID, turnID: "finished", tsMs: 40, body: .item(item)),
            ChatEntry(id: "turn-finished", turnID: "finished", tsMs: 50, body: .turn(turn)),
        ]
        return state
    }
}

@MainActor private func a4191Scene(
    _ test: @MainActor (A4191Machine, AppModel, ChatPaneSlot, BNChat) async throws -> Void
) async throws {
    let mac = A4191Machine()
    try await withFixApp(snapshot: mac.snapshot, answer: { mac.answer($0) }) { app, host in
        host.controller.feed.attach(app)
        try await a35Until("the test workspaces") { app.hosts["rec-box"]?.work.workspaces.count == 2 }
        app.work.show(workspaceID: mac.source, onHost: "rec-box")
        host.controller.home.leave()
        app.showChat(mac.chat, inWorkspace: mac.source)
        host.rootView.layoutSubtreeIfNeeded()
        try await a35Until("the chat and current workspace") {
            // Let the first watch rotate the visit before replacing its stream with the sample.
            app.chat.frontSlot?.chat.chatID == mac.chat && WorkspaceArtifactsSheet.Target(app) != nil
                && app.chat.isBehind(ofChat: mac.chat, onHost: "rec-box")
        }
        let slot = try #require(app.chat.frontSlot)
        let record = try #require(app.chat.record(of: slot.chat))
        defer { app.artifactSheet?.dismiss() }
        try await test(mac, app, slot, record)
    }
}

@MainActor private func a4191Buttons(_ app: AppModel, _ slot: ChatPaneSlot, _ state: ChatState) -> [NSButton] {
    app.chat.sampleState = { $0 == state.chat.chatID ? state : nil }
    slot.rowsAreStale = true
    app.chat.renderPane(slot)
    let list = slot.pane.list
    list.applyPending()
    list.layoutSubtreeIfNeeded()
    func collect(_ view: NSView) -> [NSButton] {
        if let button = view as? NSButton, button.identifier?.rawValue.hasPrefix("chat.artifact.") == true { return [button] }
        return view.subviews.flatMap { collect($0) }
    }
    let table = list.tableView
    return (0..<table.numberOfRows).flatMap { row -> [NSButton] in
        guard let cell = table.view(atColumn: 0, row: row, makeIfNecessary: true) else { return [] }
        return collect(cell)
    }
}

@MainActor @Test func a4191_onlyCompleteRealAnswersInEitherLayoutOfferAnExplicitVerifiedRead() async throws {
    try await a4191Scene { mac, app, slot, record in
        let list = slot.pane.list
        let settings = AppearanceSettings(defaults: MemoryDefaults())
        list.appearanceSettings = settings
        app.chat.send(ComposerAction.draftChanged("Keep this"))
        let before = mac.lists.value
        var partial = mac.state(record)
        partial.entries[0].isStreaming = true
        #expect(a4191Buttons(app, slot, partial).isEmpty)
        partial.entries[0].isStreaming = false
        partial.entries.removeLast()
        #expect(a4191Buttons(app, slot, partial).isEmpty)
        #expect(a4191Buttons(app, slot, mac.state(record, synthetic: true)).isEmpty)
        #expect(a4191Buttons(app, slot, mac.state(record, status: .failed)).isEmpty)
        for layout in [PageLayout.classic, .notion] {
            settings.layout = layout
            list.frame.size.width = 300
            let buttons = a4191Buttons(app, slot, mac.state(record))
            let button = try #require(buttons.first)
            #expect(buttons.count == 1)
            #expect(button.accessibilityLabel() == "Open artifact · Café-workspace-activity-by-project-and-quarter.html")
            let parent = try #require(button.superview)
            #expect(parent.bounds.contains(button.frame))
            #expect(button.frame.width > 0 && button.frame.width <= list.bounds.width)
        }
        #expect(mac.lists.value == before && mac.reads.value.isEmpty && app.artifactSheet == nil)
        let button = try #require(a4191Buttons(app, slot, mac.state(record)).first)
        button.performClick(nil)
        try #require(app.artifactSheet != nil)
        let overlay = try #require(app.host.shownSheet as? SheetOverlay)
        try await a35Until("the page named in the answer") {
            overlay.layoutSubtreeIfNeeded()
            return !mac.reads.value.isEmpty
        }
        let request = try #require(mac.reads.value.first)
        #expect(mac.lists.value == before + [mac.source] && mac.reads.value.count == 1)
        #expect(request.path.utf8.elementsEqual(mac.path.utf8))
        #expect(request.workspaceID == mac.source && request.workspaceCreatedMs == 20)
        #expect(app.chat.draft(of: mac.chat) == "Keep this")
        app.artifactSheet?.dismiss()
        #expect(app.host.shownSheet == nil)
    }
}

@MainActor @Test func a4191_hiddenCoveredAndStaleSourcesCannotOpenAnArtifact() async throws {
    try await a4191Scene { mac, app, slot, record in
        let before = mac.lists.value
        let state = mac.state(record)
        let button = try #require(a4191Buttons(app, slot, state).first)
        button.isHidden = true
        button.performClick(nil)
        button.isHidden = false
        #expect(app.artifactSheet == nil)
        let parent = try #require(button.superview)
        let blocker = NSView(frame: button.frame)
        parent.addSubview(blocker)
        button.performClick(nil)
        #expect(app.artifactSheet == nil)
        blocker.removeFromSuperview()
        let otherBytes = mac.path.decomposedStringWithCanonicalMapping
        #expect(mac.path == otherBytes && !mac.path.utf8.elementsEqual(otherBytes.utf8))
        let replacement = mac.state(record, name: otherBytes)
        app.chat.sampleState = { _ in replacement }
        button.performClick(nil)
        #expect(app.artifactSheet == nil)
        app.chat.sampleState = { _ in state }
        slot.approvalVisit = UUID()
        button.performClick(nil)
        #expect(app.artifactSheet == nil)
        let latest = try #require(a4191Buttons(app, slot, state).first)
        app.work.show(workspaceID: mac.other, onHost: "rec-box")
        app.work.show(workspaceID: mac.source, onHost: "rec-box")
        latest.performClick(nil)
        #expect(app.artifactSheet == nil && mac.lists.value == before && mac.reads.value.isEmpty)
    }
}
