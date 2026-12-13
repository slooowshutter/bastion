import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private func a3232State() -> ChatState {
    let items = [
        BNItem.with {
            $0.itemID = "answer"
            $0.kind = .assistantText
            $0.text = "See [[src/lib.rs:3]] and [[missing/lib.rs:3]]."
        },
        BNItem.with {
            $0.itemID = "read"
            $0.kind = .toolCall
            $0.toolKind = .read
            $0.title = "src/lib.rs:4"
            $0.status = .completed
            $0.output = "[[src/lib.rs:5]]"
        },
        BNItem.with {
            $0.itemID = "edit"
            $0.kind = .toolCall
            $0.toolKind = .edit
            $0.title = "src/lib.rs"
            $0.status = .completed
        },
    ]
    var state = ChatSamples.reference()
    state.entries = items.map { ChatEntry(id: $0.itemID, turnID: "turn", tsMs: 1, body: .item($0)) }
    state.approvals = []
    state.chat.state = .idle
    return state
}

@MainActor private func a3232View(_ label: String, in list: ChatListView) throws -> ChatTextView {
    list.applyPending()
    list.layoutSubtreeIfNeeded()
    func search(_ root: NSView) -> ChatTextView? {
        if let text = root as? ChatTextView, text.string == label { return text }
        for child in root.subviews {
            if let text = search(child) { return text }
        }
        return nil
    }
    for row in 0..<list.tableView.numberOfRows {
        if let cell = list.tableView.view(atColumn: 0, row: row, makeIfNecessary: true), let text = search(cell) { return text }
    }
    return try #require(search(list), "Missing \(label) in \(shownText(list))")
}

@MainActor private func a3232Link(_ view: ChatTextView, at index: Int) -> ChatFileReference? {
    view.textStorage?.attribute(.link, at: index, effectiveRange: nil) as? ChatFileReference
}

@MainActor @Test func a3232_bracketsAndToolClicksOpenTheSelectedEditorLine() throws {
    for (label, line) in [("See lib.rs:3 and lib.rs:3.", 3), ("lib.rs:4", 4), ("lib.rs", 1)] {
        let dock = try FixtureDock.chat()
        let slot = try #require(dock.chat.frontSlot)
        var sample = ReviewSample()
        sample.listing.items = [FileItem(path: "src/lib.rs")]
        sample.files["src/lib.rs"] = "One\nTwo\nThree\nFour"
        dock.review.sample = sample
        dock.review.forget()
        dock.chat.fileReview = dock.review
        dock.chat.sampleState = { _ in a3232State() }
        slot.rowsAreStale = true
        dock.refresh()
        dock.root.layoutSubtreeIfNeeded()
        let list = slot.pane.list
        list.expanded = ["read"]
        let view = try a3232View(label, in: list)
        let index = (label as NSString).range(of: "lib.rs").location
        let file = try #require(a3232Link(view, at: index))
        #expect(file.path == "src/lib.rs")
        #expect(dock.review.fileInFront == nil)
        let selected = try #require(dock.review.selection())
        var stale = selected
        stale.workspace.workspaceID = "other"
        dock.review.selection = { [stale] in stale }
        view.clicked(onLink: file, at: index)
        #expect(dock.review.fileInFront == nil)
        dock.review.selection = { selected }
        view.clicked(onLink: file, at: index)
        dock.root.layoutSubtreeIfNeeded()
        #expect(dock.review.fileInFront?.path == file.path)
        #expect((find(dock.root, EditorID.code) as? CodeView)?.cursorLine == line)
    }
}

@MainActor @Test func a3232_listingRefreshKeepsSelectionAndDisclosure() throws {
    let list = ChatListView()
    list.host = homeMac
    let window = host(list, size: NSSize(width: 720, height: 320))
    defer { window.orderOut(nil) }
    var actions: [ChatListAction] = []
    var opened: [ChatFileReference] = []
    list.onAction = { actions.append($0) }
    list.onFileReference = { opened.append($0) }
    list.expanded = ["read"]
    let rows = ChatRows.make(a3232State(), nestedRuns: [], timeZone: chatTimeZone, locale: chatLocale, agents: [], fileReferences: true)
    list.setRows(rows, hasOlder: false)
    let prose = try a3232View("See lib.rs:3 and lib.rs:3.", in: list)
    let step = try a3232View("lib.rs:4", in: list)
    let first = (prose.string as NSString).range(of: "lib.rs:3")
    let second = (prose.string as NSString).range(of: "lib.rs:3", options: .backwards)
    let middle = NSPoint(x: step.frame.midX, y: step.frame.midY)
    #expect(step.hitTest(middle) == nil)
    prose.setSelectedRange(first)
    var listing = FileListing()
    listing.items = [FileItem(path: "src/lib.rs")]
    let key = ReviewController.Key(hostID: "mac", workspaceID: "ws")
    list.fileListing = ChatFileListing(key, listing: listing)
    let file = try #require(a3232Link(prose, at: first.location))
    let read = try #require(a3232Link(step, at: 0))
    #expect(a3232Link(prose, at: second.location) == nil)
    #expect(prose.selectedRange() == first)
    let parent = try #require(step.superview)
    let point = parent.convert(middle, to: parent.superview)
    #expect(parent.hitTest(point) === step)
    for (view, range, source) in [(prose, first, "src/lib.rs:3"), (step, NSRange(location: 0, length: step.string.utf16.count), "src/lib.rs:4")] {
        let attributes = try #require(view.textStorage?.attributes(at: range.location, effectiveRange: nil))
        #expect(attributes[.toolTip] as? String == source)
        #expect(attributes[.underlineStyle] as? Int == NSUnderlineStyle.single.rawValue)
        view.setSelectedRange(range)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        #expect(view.writeSelection(to: pasteboard, types: view.writablePasteboardTypes))
        #expect(pasteboard.string(forType: .string) == (view.string as NSString).substring(with: range))
    }
    #expect(press(list, ChatBlockID.toolLine("read")))
    #expect(actions == [.toggle("read#output")])
    Attachment.record(try Snapshotter.png(of: list, size: list.frame.size), named: "a3232-files.png")
    listing.items = [FileItem(path: "src/lib.rs", kind: .link)]
    list.fileListing = ChatFileListing(key, listing: listing)
    #expect(a3232Link(step, at: 0) == nil && a3232Link(prose, at: first.location) == nil)
    #expect(step.hitTest(middle) == nil)
    step.clicked(onLink: read, at: 0)
    prose.clicked(onLink: file, at: first.location)
    #expect(opened.isEmpty)
    #expect(press(list, ChatBlockID.toolsToggle("read")))
    #expect(actions.last == .toggle("read"))
    listing.items = [FileItem(path: "src/lib.rs")]
    list.fileListing = ChatFileListing(key, listing: listing)
    let oldRead = try #require(a3232Link(step, at: 0))
    list.setRows([], hasOlder: false)
    list.applyPending()
    list.layoutSubtreeIfNeeded()
    step.clicked(onLink: oldRead, at: 0)
    #expect(opened.isEmpty)
}
