import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private func a3129State(_ text: String, prompt: Bool = false) -> ChatState {
    var state = ChatSamples.reference()
    let item = BNItem.with {
        $0.itemID = "file-reference"
        $0.kind = prompt ? .userMessage : .assistantText
        if prompt { $0.blocks = [.with { $0.text = text }] } else { $0.text = text }
    }
    state.entries = [ChatEntry(id: item.itemID, turnID: "turn", tsMs: 1, body: .item(item))]
    state.approvals = []
    state.chat.state = .idle
    return state
}

@MainActor private func a3129Text(_ list: ChatListView) throws -> ChatTextView {
    list.applyPending()
    list.layoutSubtreeIfNeeded()
    func search(_ root: NSView) -> ChatTextView? {
        if let text = root as? ChatTextView { return text }
        for child in root.subviews {
            if let text = search(child) { return text }
        }
        return nil
    }
    let row = try #require(list.tableView.view(atColumn: 0, row: 0, makeIfNecessary: true))
    return try #require(search(row))
}

@MainActor private func a3129Attribute(_ key: NSAttributedString.Key, _ name: String, in view: NSTextView) throws -> Any? {
    let index = (view.string as NSString).range(of: name).location
    try #require(index != NSNotFound)
    return view.textStorage?.attribute(key, at: index, effectiveRange: nil)
}

@MainActor private func a3129Click(_ view: NSTextView, _ name: String, link: Any) {
    let index = (view.string as NSString).range(of: name).location
    #expect(view.delegate?.textView?(view, clickedOnLink: link, at: index) == true)
}

@MainActor @Test func a3129_clicksReachTheCurrentWorkspaceEditor() throws {
    let path = "src/lib.rs"
    for (markdown, label, line, prompt) in [
        ("See `src/lib.rs:15`.", "src/lib.rs:15", 15, false),
        ("Read [the library](src/lib.rs).", "the library", 1, true),
        ("Read [the function](src/lib.rs:4).", "the function", 4, false),
        ("Try `src/lib.rs`.", "src/lib.rs", 1, true),
    ] {
        let dock = try FixtureDock.chat()
        let slot = try #require(dock.chat.frontSlot)
        var sample = ReviewSample()
        sample.listing.items = [FileItem(path: path)]
        sample.files[path] = (1...18).map { "line \($0)" }.joined(separator: "\n")
        dock.review.sample = sample
        dock.review.forget()
        var external: [URL] = []
        dock.chat.openLink = { external.append($0) }
        dock.chat.fileReview = dock.review
        let state = a3129State(markdown, prompt: prompt)
        dock.chat.sampleState = { _ in state }
        slot.rowsAreStale = true
        dock.refresh()
        dock.root.layoutSubtreeIfNeeded()
        let view = try a3129Text(slot.pane.list)
        let file = try #require(a3129Attribute(.link, label, in: view) as? ChatFileReference)
        let underline = try a3129Attribute(.underlineStyle, label, in: view) as? Int
        #expect(underline == NSUnderlineStyle.single.rawValue)
        #expect(file.workspace == dock.review.key && file.path == path)
        #expect(view.isSelectable && !view.isEditable)
        #expect(dock.review.fileInFront == nil && external.isEmpty)
        view.clicked(onLink: file, at: (view.string as NSString).range(of: label).location)
        dock.root.layoutSubtreeIfNeeded()
        #expect(external.isEmpty)
        #expect(dock.review.fileInFront?.path == path)
        #expect((find(dock.root, EditorID.code) as? CodeView)?.cursorLine == line)
    }
}

@MainActor @Test func a3129_filesChangeWithoutReparsingOrLosingSelection() throws {
    let source = "Read [source](src/main.swift:2) and `missing.swift`. See [web](https://example.com) or [mail](mailto:a@example.com)."
    let state = a3129State(source)
    let ordinary = chatRows(state)
    let rows = ChatRows.make(state, nestedRuns: [], timeZone: chatTimeZone, locale: chatLocale, agents: [], fileReferences: true)
    #expect(ordinary != rows)
    #expect(chatRows(state) == ordinary)
    let list = ChatListView()
    let window = host(list, size: NSSize(width: 720, height: 320))
    defer { window.orderOut(nil) }
    var external: [ChatListAction] = []
    var opened: [ChatFileReference] = []
    list.onAction = { external.append($0) }
    list.onFileReference = { opened.append($0) }
    list.setRows(rows, hasOlder: false)
    let view = try a3129Text(list)
    let initialHeight = view.frame.height
    let range = (view.string as NSString).range(of: "source")
    view.setSelectedRange(range)
    #expect(try a3129Attribute(.link, "source", in: view) == nil)
    var listing = FileListing()
    listing.items = [FileItem(path: "src/main.swift")]
    let key = ReviewController.Key(hostID: "mac", workspaceID: "ws")
    list.fileListing = ChatFileListing(key, listing: listing)
    let file = try #require(a3129Attribute(.link, "source", in: view) as? ChatFileReference)
    #expect(file.line == 2 && file.path == "src/main.swift")
    #expect(try a3129Attribute(.link, "missing.swift", in: view) == nil)
    #expect(try a3129Attribute(.underlineStyle, "missing.swift", in: view) == nil)
    #expect(view.selectedRange() == range && view.frame.height == initialHeight)
    let pasteboard = NSPasteboard.withUniqueName()
    defer { pasteboard.releaseGlobally() }
    #expect(view.writeSelection(to: pasteboard, types: view.writablePasteboardTypes))
    #expect(pasteboard.string(forType: .string) == "source")
    let web = try #require(a3129Attribute(.link, "web", in: view) as? URL)
    let mail = try #require(a3129Attribute(.link, "mail", in: view) as? URL)
    a3129Click(view, "web", link: web)
    a3129Click(view, "mail", link: mail)
    #expect(external == [.openLink(web), .openLink(mail)] && opened.isEmpty)
    list.fileListing = ChatFileListing(key, listing: FileListing())
    #expect(try a3129Attribute(.link, "source", in: view) == nil)
    #expect(try a3129Attribute(.underlineStyle, "source", in: view) == nil)
    a3129Click(view, "source", link: file)
    #expect(view.selectedRange() == range && view.frame.height == initialHeight)
    #expect(opened.isEmpty)
    list.fileListing = ChatFileListing(key, listing: listing)
    view.setSelectedRange(NSRange(location: 0, length: 0))
    Attachment.record(try Snapshotter.png(of: list, size: list.frame.size), named: "a3129-chat.png")
}

@MainActor @Test func a3129_staleTargetsAndUntrustedLinksAreInert() throws {
    let dock = try FixtureDock.chat()
    let slot = try #require(dock.chat.frontSlot)
    var sample = ReviewSample()
    sample.listing.items = [FileItem(path: "src/a.rs"), FileItem(path: "a.rs")]
    sample.files["src/a.rs"] = "One\nTwo"
    dock.review.sample = sample
    dock.review.forget()
    dock.chat.fileReview = dock.review
    var external: [URL] = []
    dock.chat.openLink = { external.append($0) }
    let state = a3129State(
        "Try `src/a.rs:2` [local](file:///src/a.rs) [app](myapp:a.rs) [encoded](src%2Fa.rs) " +
        "[entity](src/&#97;.rs) [traversal](../a.rs) [javascript](javascript:alert(1)) ![image](a.rs) and a.rs.")
    dock.chat.sampleState = { _ in state }
    slot.rowsAreStale = true
    dock.refresh()
    let view = try a3129Text(slot.pane.list)
    let name = "src/a.rs:2"
    let link = try #require(a3129Attribute(.link, name, in: view) as? ChatFileReference)
    for label in ["local", "app", "encoded", "entity", "traversal", "javascript", "image", "and a.rs"] {
        #expect(try a3129Attribute(.link, label, in: view) == nil)
    }
    for value in ["file:///src/a.rs", "myapp:a.rs", "src/a.rs", "javascript:alert(1)"] {
        a3129Click(view, name, link: try #require(URL(string: value)))
        a3129Click(view, name, link: value)
    }
    let selected = try #require(dock.review.selection())
    var otherHost = selected
    otherHost.hostID = "another-host"
    dock.review.selection = { [otherHost] in otherHost }
    a3129Click(view, name, link: link)
    var otherWorkspace = selected
    otherWorkspace.workspace.workspaceID = "another-workspace"
    dock.review.selection = { [otherWorkspace] in otherWorkspace }
    a3129Click(view, name, link: link)
    #expect(dock.review.fileInFront == nil)
    dock.review.selection = { selected }
    dock.review.isReady = { _ in false }
    a3129Click(view, name, link: link)
    dock.review.isReady = { _ in true }
    sample.listing.items = [FileItem(path: "src/a.rs", kind: .link)]
    dock.review.sample = sample
    dock.review.forget()
    dock.review.follow()
    // The old view has not rendered again yet.
    a3129Click(view, name, link: link)
    #expect(dock.review.fileInFront == nil && external.isEmpty)
}

@Test func a3129_exactSafeRegularFilesOnly() {
    let invalid = [
        "", "/usr/lib.rs", "~/src/a", "./a", "../a", "a/../b", "src//lib.rs", "src/./a", "dir/", "a\\b",
        ".GiT/config", "folder/.git/index", "src/%2e%2e/a", "a?query", "a#frag", "a\u{0}b", "a\nb", "a\tb", "a\u{202e}b",
    ]
    var listing = FileListing()
    listing.items = invalid.map { FileItem(path: $0) } + [
        FileItem(path: "src/lib.rs"), FileItem(path: "link", kind: .link), FileItem(path: "link/child"),
        FileItem(path: "submodule", kind: .submodule), FileItem(path: "removed", state: .deleted),
        FileItem(path: "ambiguous"), FileItem(path: "ambiguous", kind: .link), FileItem(path: "café"),
    ]
    let files = ChatFileListing(ReviewController.Key(hostID: "mac", workspaceID: "ws"), listing: listing)
    let rejected = ["src/lib.rs:0", "src/lib.rs:+3", "src/lib.rs:-3", "src/lib.rs:2:5", "src/lib.rs:", "src/lib.rs:999999999999999999999",
                    "src/lib.rs#L2", "link", "link/child", "submodule", "removed", "ambiguous", "cafe\u{301}", "SRC/lib.rs", "lib.rs"]
    for input in invalid + rejected { #expect(files.reference(input) == nil, "\(input) should not open") }
    #expect(files.reference("src/lib.rs")?.path == "src/lib.rs")
    #expect(files.reference("src/lib.rs:15")?.line == 15)
}
