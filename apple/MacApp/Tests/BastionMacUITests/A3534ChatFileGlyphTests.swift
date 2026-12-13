import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private func a3534Listing() -> ChatFileListing {
    var files = FileListing()
    files.items = ["src/main.swift", "guide.md", "data.sql", "src/café.rs"].map { FileItem(path: $0) }
    return ChatFileListing(.init(hostID: "mac", workspaceID: "one"), listing: files)
}

private func a3534Rows(_ message: String, prompt: Bool = false, step: Bool = false) -> [ChatRow] {
    var state = ChatSamples.reference()
    let item = BNItem.with {
        $0.itemID = "message"
        $0.kind = prompt ? .userMessage : .assistantText
        if prompt { $0.blocks = [.with { $0.text = message }] } else { $0.text = message }
    }
    state.entries = [ChatEntry(id: item.itemID, turnID: "turn", tsMs: 1, body: .item(item))]
    if step {
        let read = BNItem.with {
            $0.itemID = "read"
            $0.kind = .toolCall
            $0.toolKind = .read
            $0.title = "src/main.swift:2"
            $0.status = .completed
            $0.output = "Done"
        }
        state.entries.append(ChatEntry(id: read.itemID, turnID: "turn", tsMs: 2, body: .item(read)))
    }
    state.approvals = []
    state.chat.state = .idle
    return ChatRows.make(state, nestedRuns: [], timeZone: chatTimeZone, locale: chatLocale, agents: [], fileReferences: true)
}

@MainActor private func a3534Text(_ list: ChatListView, containing word: String) throws -> ChatTextView {
    list.applyPending()
    list.layoutSubtreeIfNeeded()
    func lookup(_ view: NSView) -> ChatTextView? {
        if let text = view as? ChatTextView, text.string.contains(word) { return text }
        for child in view.subviews {
            if let text = lookup(child) { return text }
        }
        return nil
    }
    for index in 0..<list.tableView.numberOfRows {
        if let row = list.tableView.view(atColumn: 0, row: index, makeIfNecessary: true), let text = lookup(row) { return text }
    }
    return try #require(lookup(list))
}

@MainActor private func a3534Color(_ text: ChatTextView, _ word: String) throws -> NSColor {
    let range = (text.string as NSString).range(of: word)
    try #require(range.location != NSNotFound)
    return try #require(text.textStorage?.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? NSColor)
}

@MainActor @Test func a3534_notionDrawsFileTypesAndRedInlineCodeWithoutChangingTheTextOrClickTarget() throws {
    let list = ChatListView()
    let window = host(list, size: NSSize(width: 720, height: 330))
    defer { window.orderOut(nil) }
    let settings = AppearanceSettings(defaults: MemoryDefaults())
    list.appearanceSettings = settings
    list.expanded = ["read"]
    list.fileListing = a3534Listing()
    var opened: [String] = []
    list.onFileReference = { opened.append($0.path) }
    let words = "Check `x + 1` in `src/main.swift:4`. See [📚 guide](guide.md), [[data.sql:3]], [web](https://example.com) and `missing.swift`."
    list.setRows(a3534Rows(words, step: true), hasOlder: false)
    let original = try a3534Text(list, containing: "Check")
    let spoken = original.accessibilityValue() as? String
    #expect(original.fileGlyphs().isEmpty)
    #expect(try a3534Color(original, "x + 1") == Theme.Color.text)
    settings.layout = .notion
    let text = try a3534Text(list, containing: "Check")
    #expect(try a3534Color(text, "x + 1") == Theme.Color.del)
    #expect(try a3534Color(text, "missing.swift") == Theme.Color.del)
    #expect(text.string == original.string)
    #expect(text.isAccessibilityElement() == original.isAccessibilityElement())
    #expect(text.accessibilityRole() == original.accessibilityRole())
    #expect((text.accessibilityValue() as? String) == spoken)
    let web = (text.string as NSString).range(of: "web")
    #expect(text.textStorage?.attribute(.link, at: web.location, effectiveRange: nil) is URL)
    let marks = text.fileGlyphs()
    #expect(marks.map { $0.file.path } == ["src/main.swift", "guide.md", "data.sql"])
    let step = try a3534Text(list, containing: "main.swift:2")
    #expect(step.fileGlyphs().first?.file.line == 2)
    let first = try #require(marks.first)
    try A905Pointer(window: window).click(at: CGPoint(x: first.rect.midX, y: first.rect.midY), in: text)
    #expect(opened == ["src/main.swift"])
    Attachment.record(try Snapshotter.png(of: list, size: list.frame.size), named: "a3534-links.png")
    settings.layout = .classic
    let again = try a3534Text(list, containing: "Check")
    #expect(again.fileGlyphs().isEmpty && again.string == original.string)
    #expect(try a3534Color(again, "x + 1") == Theme.Color.text)
}

@MainActor @Test func a3534_aFileListRefreshKeepsTheBottomOfTheConversationInView() throws {
    let list = ChatListView()
    let window = host(list, size: NSSize(width: 336, height: 245))
    defer { window.orderOut(nil) }
    let settings = AppearanceSettings(defaults: MemoryDefaults())
    settings.layout = .notion
    list.appearanceSettings = settings
    let paragraph = "Review `src/main.swift` alongside `guide.md` before updating `data.sql`."
    list.setRows(a3534Rows(Array(repeating: paragraph, count: 18).joined(separator: "\n\n")), hasOlder: false)
    list.applyPending()
    list.scrollToBottom()
    #expect(list.isAtBottom && list.tableView.frame.height > list.bounds.height)
    list.fileListing = a3534Listing()
    #expect(list.isAtBottom)
    list.fileListing = nil
    #expect(list.isAtBottom)
}

@MainActor @Test func a3534_refreshAndFontChangesKeepTheSelectedCharactersAndOnlyRemeasureChangedLinks() throws {
    let list = ChatListView()
    let window = host(list, size: NSSize(width: 360, height: 420))
    defer { window.orderOut(nil) }
    let settings = AppearanceSettings(defaults: MemoryDefaults())
    settings.layout = .notion
    list.appearanceSettings = settings
    list.setRows(a3534Rows("Read 🧑🏽‍💻 `src/café.rs` and [source](src/main.swift)."), hasOlder: false)
    let text = try a3534Text(list, containing: "Read")
    let range = (text.string as NSString).range(of: "🧑🏽‍💻 src/café.rs")
    try #require(range.location != NSNotFound)
    text.setSelectedRange(range)
    #expect(text.fileGlyphs().isEmpty)
    list.fileListing = a3534Listing()
    let linked = try a3534Text(list, containing: "Read")
    #expect(linked.selectedRange() == range && linked.fileGlyphs().count == 2)
    let measured = list.measuredRows
    list.fileListing = a3534Listing()
    #expect(list.measuredRows == measured)
    settings.chatSize = 15.5
    let large = try a3534Text(list, containing: "Read")
    #expect(large.selectedRange() == range && large.fileGlyphs().count == 2)
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    #expect(large.writeSelection(to: pasteboard, types: large.writablePasteboardTypes))
    #expect(pasteboard.string(forType: .string) == "🧑🏽‍💻 src/café.rs")
    list.fileListing = nil
    let unlinked = try a3534Text(list, containing: "Read")
    #expect(unlinked.selectedRange() == range && unlinked.fileGlyphs().isEmpty)
    #expect(unlinked.textStorage?.attribute(.link, at: NSMaxRange(range) - 1, effectiveRange: nil) == nil)
}

@MainActor @Test func a3534_wrappedFilesStayInsideTheirTextAndFencedCodeGetsNoGlyphs() throws {
    for prompt in [false, true] {
        let list = ChatListView()
        let window = host(list, size: NSSize(width: 302, height: 600))
        defer { window.orderOut(nil) }
        let settings = AppearanceSettings(defaults: MemoryDefaults())
        settings.layout = .notion
        list.appearanceSettings = settings
        list.fileListing = a3534Listing()
        let words = "Review `src/main.swift` then `guide.md` and `src/café.rs`, followed by `data.sql`"
        list.setRows(a3534Rows(words + "\n\n```\nsrc/main.swift\n```", prompt: prompt), hasOlder: false)
        for size: CGFloat in [12.5, 15.5] {
            settings.chatSize = size
            let text = try a3534Text(list, containing: "Review")
            let layout = try #require(text.layoutManager)
            let container = try #require(text.textContainer)
            layout.ensureLayout(for: container)
            let marks = text.fileGlyphs()
            #expect(marks.count == 4)
            #expect(layout.usedRect(for: container).height <= text.bounds.height + 1)
            for mark in marks {
                let glyph = layout.glyphRange(forCharacterRange: NSRange(location: mark.index, length: 1), actualCharacterRange: nil)
                let span = layout.boundingRect(forGlyphRange: glyph, in: container)
                #expect(mark.rect.minX > span.minX && mark.rect.maxX <= text.bounds.maxX)
            }
        }
        Attachment.record(try Snapshotter.png(of: list, size: list.frame.size), named: prompt ? "a3534-owner.png" : "a3534-answer.png")
        list.setRows(a3534Rows("```\nsrc/main.swift\n```", prompt: prompt), hasOlder: false)
        let code = try a3534Text(list, containing: "src/main.swift")
        #expect(code.fileGlyphs().isEmpty)
        #expect(try a3534Color(code, "src/main.swift") == Theme.Color.body)
    }
}
