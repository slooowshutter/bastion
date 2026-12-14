import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor private func a3675Keep(_ path: String, _ symbol: String, in scene: FixtureDock) throws -> EditorView {
    let source = "let \(symbol) = 1\n// \(symbol)\n"
    scene.review.openEditor(path, content: .with {
        $0.path = path
        $0.revision = "original"
        $0.text = true
        $0.data = Data(source.utf8)
        $0.bytes = UInt64($0.data.count)
    })
    scene.root.layoutSubtreeIfNeeded()
    let editor = try #require(scene.view.panel(DockReviewHost.filePanelID(path))?.view as? EditorView)
    let keep = try #require(editor.onKeepOpen)
    keep()
    return editor
}

@MainActor private func a3675Visit(_ scene: FixtureDock, _ workspace: String, host: String = Fixture.workHostID) {
    scene.work.show(workspaceID: workspace, onHost: host)
    scene.root.layoutSubtreeIfNeeded()
    #expect(scene.review.key?.hostID == host && scene.review.key?.workspaceID == workspace)
}

@MainActor @Test func a3675_keptEditorsRetainTheSplitOrderActiveChatAndDraft() throws {
    let scene = try FixtureDock.chat(defaults: MemoryDefaults())
    let chat = DockChatHost.panelID(try #require(scene.chat.shown).chatID)
    let first = try a3675Keep("models/Item.swift", "model", in: scene)
    try a35Type(first, "let local = 2")
    let second = try a3675Keep("views/Item.swift", "view", in: scene)
    let doc = "file:models/Item.swift"
    let preview = "file:views/Item.swift"
    let group = try #require(scene.view.model.group(holding: doc)?.id)
    scene.view.change { layout in
        layout.move(preview, to: group, edge: .bottom)
        layout.move(doc, to: group, at: 0)
        layout.activate(chat)
    }
    let before = scene.view.model
    a3675Visit(scene, "ws-f1")
    #expect(scene.view.panel(doc) == nil && scene.view.panel(preview) == nil)
    let other = try a3675Keep("models/Item.swift", "other", in: scene)
    #expect(other !== first)
    a3675Visit(scene, Fixture.chatWorkspaceID)
    #expect(scene.view.model.group(holding: doc)?.tabs == before.group(holding: doc)?.tabs)
    #expect(scene.view.model.group(holding: chat)?.active == chat)
    #expect(scene.view.model.group(holding: preview)?.id == before.group(holding: preview)?.id)
    #expect(scene.view.panel(doc)?.view === first && scene.view.panel(preview)?.view === second)
    #expect(first.isDirty && first.text == "let local = 2")
    #expect(first.window == nil && second.window === scene.dock.window)
    Attachment.record(try Snapshotter.png(of: scene.root, size: scene.root.bounds.size, scale: 1), named: "a3675-restored.png")
    scene.view.change { $0.close(preview) }
    a3675Visit(scene, "ws-f1")
    #expect(scene.view.panel(doc)?.view === other)
    a3675Visit(scene, Fixture.chatWorkspaceID)
    #expect(scene.view.panel(preview) == nil && scene.view.panel(doc)?.view === first)
}

@MainActor @Test func a3675_aFileStaysInFrontUnlessEvenTheSameChatWasRequested() throws {
    let scene = try FixtureDock.chat(defaults: MemoryDefaults())
    let chat = try #require(scene.chat.shown)
    let panel = DockChatHost.panelID(chat.chatID)
    let first = try a3675Keep("One.swift", "one", in: scene)
    a3675Visit(scene, "ws-f1")
    a3675Visit(scene, Fixture.chatWorkspaceID)
    #expect(scene.view.model.group(holding: panel)?.active == "file:One.swift")
    #expect(first.window === scene.dock.window)
    a3675Visit(scene, "ws-f1")
    scene.chat.show(chat.chatID, inWorkspace: chat.workspaceID)
    a3675Visit(scene, Fixture.chatWorkspaceID)
    #expect(scene.view.model.group(holding: panel)?.active == panel && first.window == nil)
    scene.review.openFile("One.swift", line: 2)
    a3675Visit(scene, "ws-f1")
    a3675Visit(scene, Fixture.chatWorkspaceID)
    #expect(scene.view.model.group(holding: panel)?.active == "file:One.swift")
    scene.chat.show(chat.chatID, inWorkspace: chat.workspaceID)
    scene.refresh()
    #expect(scene.view.model.group(holding: panel)?.active == panel)
}

@MainActor @Test func a3675_keyboardInTheOtherEditorTargetsItsSymbolsAndLines() throws {
    let scene = try FixtureDock.chat(defaults: MemoryDefaults())
    let window = try #require(scene.dock.window)
    let palette = scene.dock.controller.palette
    defer { palette.close() }
    let first = try a3675Keep("One.swift", "firstValue", in: scene)
    let second = try a3675Keep("Two.swift", "secondValue", in: scene)
    let group = try #require(scene.view.model.group(holding: "file:One.swift")?.id)
    scene.view.change { $0.move("file:Two.swift", to: group, edge: .right) }
    scene.root.layoutSubtreeIfNeeded()
    let left = try #require(find(first, CodeViewID.text) as? NSTextView)
    let right = try #require(find(second, CodeViewID.text) as? NSTextView)
    #expect(window.makeFirstResponder(right))
    #expect(window.makeFirstResponder(left))
    #expect(window.firstResponder === left && scene.review.fileInFront?.path == "One.swift")
    palette.open("@", animated: false)
    #expect(palette.items.map(\.label) == ["firstValue"])
    palette.setText(":2")
    #expect(palette.items.first?.detail == "One.swift")
    palette.runSelected()
    #expect((find(first, EditorID.code) as? CodeView)?.cursorLine == 2 && window.firstResponder === left)
    #expect(window.makeFirstResponder(right))
    #expect(scene.review.fileInFront?.path == "Two.swift" && window.firstResponder === right)
    palette.open("@", animated: false)
    #expect(palette.items.map(\.label) == ["secondValue"])
}

@MainActor @Test func a3675_sameWorkspaceAndPathOnAnotherHostDoNotAdoptTheEditor() throws {
    let scene = try FixtureDock.chat(defaults: MemoryDefaults())
    let hosts = scene.work.hosts().map { WorkHost(chip: $0.chip, work: Fixture.chatWorkState()) }
    let second = try #require(hosts.first { $0.chip.id != Fixture.workHostID }?.chip.id)
    scene.work.hosts = { hosts }
    scene.chat.hosts = { hosts }
    scene.review.hosts = { hosts }
    let local = try a3675Keep("One.swift", "one", in: scene)
    let panel = "file:One.swift"
    let home = try #require(scene.view.model.group(holding: panel)?.id)
    scene.view.change { $0.move(panel, to: home, edge: .bottom) }
    a3675Visit(scene, Fixture.chatWorkspaceID, host: second)
    #expect(scene.view.panel(panel) == nil)
    let remote = try a3675Keep("One.swift", "two", in: scene)
    let foreign = try #require(scene.review.editorTabs.first)
    a3675Visit(scene, Fixture.chatWorkspaceID)
    let key = try #require(scene.review.key)
    #expect(!scene.review.canRestore(foreign, for: key))
    #expect(scene.view.model.group(holding: panel)?.id != home && scene.view.panel(panel)?.view === local)
    #expect(remote.window == nil && local.window === scene.dock.window)
    a3675Visit(scene, Fixture.chatWorkspaceID, host: second)
    #expect(scene.view.panel(panel)?.view === remote && remote.text.contains("two"))
}

@MainActor @Test func a3675_unknownAndStalePanelsDoNotAuthorizeReadsOrWrites() async throws {
    try await withA35 { bench in
        let scene = bench.window
        let first = try a3675Keep("One.swift", "one", in: scene)
        try a35Type(first, "let local = 2")
        let key = try #require(scene.review.key)
        let session = try #require(scene.review.editorTabs.first)
        let reviewHost = scene.dock.reviewHost
        var layout = scene.view.model
        layout.add("file:unknown.swift")
        layout.add("file:.env.example")
        reviewHost.leaveWorkspace()
        let restored = reviewHost.restoreKept(layout, for: key, explicitChat: false)
        #expect(restored)
        #expect(scene.view.panel("file:One.swift")?.view === first)
        #expect(scene.view.panel("file:.env.example") == nil && scene.view.panel("file:unknown.swift") == nil)
        try await withA35 { other in
            // A live fixture renders on stream events. Leave and re-enter
            // in one main-actor turn, as DockAppHost.enter does.
            reviewHost.leaveWorkspace()
            #expect(scene.view.panel("file:One.swift") == nil)
            let replacement = other.connection
            scene.review.connection = { _ in replacement }
            #expect(!scene.review.canRestore(session, for: key))
            let stale = reviewHost.restoreKept(layout, for: key, explicitChat: false)
            #expect(!stale && scene.view.panel("file:One.swift") == nil)
            let failed = await scene.review.saveUnsavedEditors()
            #expect(failed?.path == "One.swift" && first.isDirty && first.text == "let local = 2")
            let files = await other.commands { body -> String? in
                switch body {
                case .readFile(let file): return file.path
                case .writeFile(let file): return file.path
                default: return nil
                }
            }
            #expect(files.isEmpty)
        }
    }
}

@MainActor @Test func a3675_aRestoredTerminalDoesNotDisplaceTheFileUntilAsked() throws {
    let scene = try FixtureDock.chat(defaults: MemoryDefaults())
    let selected = try #require(scene.dock.model.selectedTabID)
    let terminal = DockAppHost.terminalPanelID(selected)
    let first = try a3675Keep("One.swift", "one", in: scene)
    let group = try #require(scene.view.model.group(holding: "file:One.swift")?.id)
    scene.view.change { layout in
        layout.move(terminal, to: group, at: 0)
        layout.activate("file:One.swift")
    }
    a3675Visit(scene, "ws-f1")
    scene.dock.model.selectedTabID = nil
    a3675Visit(scene, Fixture.chatWorkspaceID)
    #expect(scene.view.model.group(holding: terminal)?.active == "file:One.swift" && first.window === scene.dock.window)
    scene.show(.terminal)
    #expect(scene.view.model.group(holding: terminal)?.active == terminal && first.window == nil)
}

@MainActor @Test func a3675_thePreviewReturnsWithoutTakingTheKeptFilesPlace() throws {
    let scene = try FixtureDock.chat(defaults: MemoryDefaults())
    let first = try a3675Keep("One.swift", "one", in: scene)
    scene.review.openFile(Fixture.reviewFile, line: 2)
    let preview = try #require(scene.view.panel(DockReviewHost.filePanelID(Fixture.reviewFile))?.view as? EditorView)
    try a35Type(preview, "let local = 2")
    a3675Visit(scene, "ws-f1")
    a3675Visit(scene, Fixture.chatWorkspaceID)
    #expect(scene.review.fileInFront?.path == Fixture.reviewFile && preview.window === scene.dock.window)
    scene.review.openFile("One.swift", line: nil)
    a3675Visit(scene, "ws-f1")
    a3675Visit(scene, Fixture.chatWorkspaceID)
    #expect(scene.review.fileInFront?.path == "One.swift" && first.window === scene.dock.window)
    #expect(preview.window == nil && preview.isDirty && preview.text == "let local = 2")
}
