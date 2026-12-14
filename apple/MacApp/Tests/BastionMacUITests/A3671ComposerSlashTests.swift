import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func composer71(
    _ test: @MainActor (A35Bench, ComposerView, NSTextView) async throws -> Void
) async throws {
    try await withA35 { bench in
        let chat = bench.chat
        chat.fileReview = bench.review
        bench.review.reviewChat = chat
        let id = try #require(chat.shown)
        var record = try #require(chat.record(of: id))
        record.state = .idle
        record.pendingApprovals = 0
        record.queued = 0
        record.lastSeq = 0
        a35ChangeWork(bench) { work in
            work.chats.removeAll { $0.chatID == id.chatID }
            work.chats.append(record)
        }
        try await a35Until("the session is being watched") {
            await bench.host.subscribed.contains("session:" + id.chatID)
        }
        chat.sampleState = { _ in nil }
        await bench.host.resetSession(record)
        try await a35Until("the active workspace has an idle chat") {
            chat.frontSlot?.model?.state.chat.chatID == id.chatID && chat.frontSlot?.model?.state.sessionState == .idle
        }
        chat.render()
        bench.layout()
        let box = try #require(chat.frontSlot?.pane.composer)
        let text = try #require(find(box, ComposerID.text) as? NSTextView)
        let window = try #require(text.window)
        try #require(window.makeFirstResponder(text))
        try testInput71("", in: text)
        try await test(bench, box, text)
    }
}

@MainActor private func testInput71(_ value: String, in text: NSTextView) throws {
    try #require(text.isEditable)
    text.insertText(value, replacementRange: NSRange(location: 0, length: text.string.utf16.count))
    try #require(text.string == value)
}

@MainActor @Test func a3671_matchesOnlyOneLocalPrefixAndKeepsAgentWords() throws {
    #expect(ComposerSlash.matches("/") == ComposerSlash.allCases)
    #expect(ComposerSlash.matches("/m") == [.merge, .model])
    #expect(ComposerSlash.matches("/mo") == [.model])
    for text in ["", " /pr", "find /new", "/merge x", "/terminal\n", "/skills", "//", "/."] {
        #expect(ComposerSlash.matches(text).isEmpty)
    }
}

@MainActor @Test func a3671_keyboardShowsRealChangesWithoutSendingOrLosingTheDraft() async throws {
    try await composer71 { bench, box, text in
        var opened = [DrawerKind]()
        bench.review.openDrawer = { opened.append($0) }
        try testInput71("/", in: text)
        bench.layout()
        let menu = try #require(box.slashMenu)
        let names = menu.source.items.map(\.title)
        #expect(names.count == 7 && names.last == "Use as text")
        #expect(menu.source.items[1].isEnabled == false)
        Attachment.record(try Snapshotter.png(of: bench.root, size: bench.root.frame.size), named: "a3671-slash.png")
        let escape = try bench.key(53, "\u{1b}")
        #expect(box.handleKey(escape))
        #expect(text.string == "/" && box.slashMenu == nil)
        try testInput71("/changes", in: text)
        try #require(box.slashMenu?.source.items.first?.isEnabled == true)
        let enter = try bench.key(36, "\r")
        #expect(box.handleKey(enter))
        #expect(opened == [.changes])
        #expect(box.slashMenu == nil && box.model.draft == "/changes")
    }
}

@MainActor @Test func a3671_useAsTextAndExpiredChoicesCannotActInAnotherChat() async throws {
    try await composer71 { bench, box, text in
        var opened = [DrawerKind]()
        bench.review.openDrawer = { opened.append($0) }
        try testInput71("/ch", in: text)
        let old = try #require(box.slashMenu)
        let down = try bench.key(125, "")
        let enter = try bench.key(36, "\r")
        #expect(box.handleKey(down) && box.handleKey(enter))
        #expect(box.slashMenu == nil)
        #expect(opened.isEmpty && box.model.draft == "/ch")
        try testInput71("/changes live", in: text)
        #expect(box.slashMenu == nil)
        try testInput71("/changes", in: text)
        let next = try #require(box.slashMenu)
        old.onPick?(0)
        #expect(opened.isEmpty && box.slashMenu === next)
        bench.chat.isReady = { _ in false }
        next.onPick?(0)
        #expect(opened.isEmpty && box.model.draft == "/changes")
    }
}

@MainActor @Test func a3671_attachmentsAndPendingDecisionsKeepTheirExistingControls() async throws {
    try await composer71 { bench, box, text in
        var composer = box.model
        composer.attachments = [ComposerAttachment(id: "item", name: "test.txt", bytes: 42, isImage: false, state: .ready(path: "test.txt"))]
        box.model = composer
        try testInput71("/new", in: text)
        #expect(box.slashMenu == nil && text.string == "/new")
        composer.attachments = []
        box.model = composer
        let current = try #require(bench.chat.shown)
        var waiting = try #require(bench.chat.record(of: current))
        waiting.pendingApprovals = 1
        await bench.host.resetSession(waiting)
        try await a35Until("the pending request") { bench.chat.model?.state.chat.pendingApprovals == 1 }
        try testInput71("/new", in: text)
        #expect(box.slashMenu == nil)
    }
}
