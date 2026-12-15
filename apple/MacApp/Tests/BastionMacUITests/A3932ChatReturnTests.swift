import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private struct A3932Host: Sendable {
    let workspace = BastionID.make()
    let first = BastionID.make()
    let second = BastionID.make()
    let path = "Sources/Map.swift"
    let extra = "Sources/Station.swift"
    let reads = Shared<[String]>([])
    let writes = Shared(0)

    var snapshot: BNHostSnapshot {
        let organization = BastionID.make(), project = BastionID.make()
        return .with { state in
            state.organizations = [.with { $0.organizationID = organization; $0.name = "Studio" }]
            state.projects = [.with {
                $0.projectID = project; $0.organizationID = organization; $0.name = "Maps"; $0.kind = .folder; $0.createdMs = 10
            }]
            state.workspaces = [.with {
                $0.projectID = project; $0.workspaceID = workspace; $0.name = "Review"; $0.createdMs = 20; $0.state = .ready
            }]
            state.chats = [first, second].enumerated().map { index, chat in
                .with {
                    $0.workspaceID = workspace; $0.chatID = chat; $0.title = "Station map"
                    $0.createdMs = UInt64(index + 30); $0.agent = "claude"; $0.state = .idle
                }
            }
        }
    }

    func answer(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .listFiles:
            return .files(.with { files in
                files.entries = [path, extra, ".env"].map { name in
                    .with { $0.path = name; $0.kind = .file; $0.git = .clean }
                }
            })
        case .readFile(let file):
            if file.maxBytes > 0 { reads.change { $0.append(file.path) } }
            return a35File(file.path, "let count = 3", revision: "saved", withData: file.maxBytes > 0)
        case .sendPrompt, .createChat, .writeFile:
            writes.change { $0 += 1 }
            return nil
        default: return nil
        }
    }
}

@MainActor private struct A3932Scene {
    let app: AppModel
    let dock: DockView
    let host: A3932Host
    var file: String { DockReviewHost.filePanelID(host.path) }
    var origin: String { DockChatHost.panelID(host.first) }
    var other: String { DockChatHost.panelID(host.second) }

    func openFromFirstChat() async throws -> EditorView {
        let slot = try #require(app.chat.slots[host.first])
        app.chat.renderPane(slot)
        let reference = try #require(slot.pane.list.fileListing?.reference(host.path))
        let open = try #require(slot.pane.list.onFileReference)
        open(reference)
        try await a35Until("the requested source file") { app.review.fileInFront?.text == "let count = 3" }
        dock.window?.contentView?.layoutSubtreeIfNeeded()
        let editor = try #require(dock.panel(file)?.view as? EditorView)
        try #require(editor.onChatReturn != nil)
        return editor
    }
}

@MainActor private func a3932Scene(_ test: @MainActor (A3932Scene) async throws -> Void) async throws {
    let source = A3932Host()
    try await a2206Layout(.notion) {
        try await withFixApp(snapshot: source.snapshot, answer: { source.answer($0) }) { app, host in
            let owner = host.controller
            owner.feed.attach(app)
            owner.window?.setContentSize(NSSize(width: 1780, height: 900))
            try await a35Until("both live chats") { app.hosts["rec-box"]?.work.chats.count == 2 }
            app.work.show(workspaceID: source.workspace, onHost: "rec-box")
            owner.home.leave()
            app.showChat(source.first, inWorkspace: source.workspace)
            app.review.loadFiles()
            host.rootView.layoutSubtreeIfNeeded()
            try await a35Until("the selected pane and listing") {
                app.chat.slots[source.first] != nil && app.review.listing?.items.count == 3
            }
            try await test(A3932Scene(app: app, dock: owner.dock, host: source))
            #expect(source.writes.value == 0)
        }
    }
}

@MainActor @Test func a3932_returnsToTheExactSameTitleTabWithSelectionAndDraftIntact() async throws {
    try await a3932Scene { scene in
        let editor = try await scene.openFromFirstChat()
        let button = try #require(find(editor, "editor.backToChat") as? NSButton)
        let glyph = try #require(find(editor, "editor.fileGlyph"))
        let path = try #require(find(editor, EditorID.path) as? NSTextField)
        let language = try #require(find(editor, EditorID.language) as? NSTextField)
        let keep = try #require(editor.onKeepOpen)
        keep()
        let text = try #require(find(editor, CodeViewID.text) as? NSTextView)
        let draft = String(repeating: "let stop = 12\n", count: 160)
        try a35Type(editor, draft)
        editor.layoutSubtreeIfNeeded()
        #expect(!button.isHidden && button.accessibilityLabel() == "Back to Station map")
        #expect(!glyph.isHidden && glyph.frame.maxX < path.frame.minX && path.stringValue.contains("Map.swift"))
        #expect(!language.isHidden && language.stringValue == "Swift" && language.frame.maxX < button.frame.minX)
        let frame = editor.frame
        Attachment.record(try Snapshotter.png(of: editor, size: editor.bounds.size, scale: 1), named: "a3932-chat-return.png")
        editor.frame = frame
        let code = try #require(find(editor, EditorID.code) as? CodeView)
        code.show(line: 160, flash: false)
        let mark = NSRange(location: draft.utf16.count - 4, length: 2)
        text.setSelectedRange(mark)
        let scroll = try #require(text.enclosingScrollView?.contentView.bounds.origin)
        #expect(scroll.y > 0 && text.selectedRange() == mark)
        #expect(editor.chatReturnVisible)
        #expect((scene.app.host as? DockAppHost)?.reviewHost.presents(editor, path: scene.host.path) == true)
        #expect(!scene.app.anySheetOpen())
        let order = scene.dock.model.group(holding: scene.file)?.tabs
        let reads = scene.host.reads.value
        button.performClick(nil)
        #expect(scene.dock.model.group(holding: scene.origin)?.active == scene.origin)
        #expect(scene.app.chat.shown?.chatID == scene.host.first)
        #expect(scene.dock.model.group(holding: scene.file)?.tabs == order)
        #expect(scene.dock.panel(scene.file)?.view === editor && editor.isDirty && editor.text == draft)
        #expect(scene.app.review.editorTabs.first?.kept == true && scene.host.reads.value == reads)
        scene.dock.change(using: scene.file) { $0.activate(scene.file) }
        scene.dock.window?.contentView?.layoutSubtreeIfNeeded()
        #expect(scene.dock.model.group(holding: scene.file)?.active == scene.file)
        #expect(text.selectedRange() == mark && text.enclosingScrollView?.contentView.bounds.origin == scroll)
    }
}

@MainActor @Test func a3932_linkInASplitKeepsTheOriginalTabAndFileHistorySeparate() async throws {
    try await a3932Scene { scene in
        let dock = scene.dock, review = scene.app.review
        let source = try #require(dock.model.group(holding: scene.origin)?.id)
        dock.change { $0.move(scene.other, to: source, edge: .right) }
        dock.window?.contentView?.layoutSubtreeIfNeeded()
        let editor = try await scene.openFromFirstChat()
        let keep = try #require(editor.onKeepOpen)
        keep()
        let stale = try #require(editor.onChatReturn)
        review.openFile(scene.host.extra, line: nil)
        try await a35Until("the second file") { review.fileInFront?.path == scene.host.extra && review.fileInFront?.text == "let count = 3" }
        let otherFile = try #require(review.editorTabs.first?.view)
        #expect(otherFile.onChatReturn == nil && review.canGoBack)
        stale()
        #expect(review.fileInFront?.path == scene.host.extra)
        let previous = try #require(find(otherFile, "editor.back") as? NSButton)
        previous.performClick(nil)
        #expect(review.fileInFront?.path == scene.host.path)
        // The second file can open in the other chat's group. Put that chat in front
        // again so this action must leave the other side of the split alone.
        dock.change(using: scene.other) { $0.activate(scene.other) }
        dock.window?.contentView?.layoutSubtreeIfNeeded()
        let chat = try #require(editor.onChatReturn)
        #expect(editor.chatReturnVisible)
        #expect(dock.model.group(holding: scene.other)?.active == scene.other)
        let groups = dock.model.groups.map(\.tabs)
        chat()
        #expect(dock.model.groups.map(\.tabs) == groups)
        #expect(dock.model.group(holding: scene.origin)?.active == scene.origin)
        #expect(dock.model.group(holding: scene.other)?.active == scene.other)
        #expect(scene.app.chat.shown?.chatID == scene.host.first && dock.panel(scene.file)?.view === editor)
    }
}

@MainActor @Test func a3932_rejectsCoveredClosedReplacedOrInterruptedTargetsAndHidesInClassic() async throws {
    try await a3932Scene { scene in
        let editor = try await scene.openFromFirstChat()
        let button = try #require(find(editor, "editor.backToChat") as? NSButton)
        let back = try #require(editor.onChatReturn)
        let app = scene.app, dock = scene.dock
        let owner = try #require((app.host as? DockAppHost)?.controller)
        AppearanceSettings.current.layout = .classic
        editor.layoutSubtreeIfNeeded()
        #expect(button.isHidden && find(editor, "editor.fileGlyph")?.isHidden == true)
        back()
        #expect(dock.model.group(holding: scene.file)?.active == scene.file)
        AppearanceSettings.current.layout = .notion
        editor.layoutSubtreeIfNeeded()
        #expect(!button.isHidden)
        let size = editor.bounds.size
        editor.setFrameSize(NSSize(width: 124, height: size.height))
        editor.layoutSubtreeIfNeeded()
        #expect(button.isHidden && find(editor, EditorID.state)?.isHidden == false)
        editor.setFrameSize(size)
        editor.layoutSubtreeIfNeeded()
        owner.palette.open(">", animated: false)
        back()
        #expect(dock.model.group(holding: scene.file)?.active == scene.file)
        owner.palette.close()
        let original = try #require(app.hosts["rec-box"])
        let origin = try #require(original.work.chats.firstIndex { $0.chatID == scene.host.first })
        app.hosts["rec-box"]?.work.chats[origin].createdMs += 1
        back()
        #expect(dock.model.group(holding: scene.file)?.active == scene.file)
        app.hosts["rec-box"] = original
        app.hosts["rec-box"]?.connectionState = .disconnected
        back()
        #expect(dock.model.group(holding: scene.file)?.active == scene.file)
        app.hosts["rec-box"] = original
        dock.change { $0.close(scene.origin) }
        back()
        #expect(button.isHidden && editor.onChatReturn == nil)
        #expect(dock.model.group(holding: scene.origin) == nil)
        #expect(dock.model.group(holding: scene.file)?.active == scene.file)
    }
}
