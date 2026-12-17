import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

private let a4621List = BNWorkspaceDiff.with {
    $0.base = "origin/main"
    $0.files = [
        .with { $0.path = "app/New.swift"; $0.status = .added; $0.added = 5; $0.removed = 0 },
        .with { $0.path = "lib/Chart.swift"; $0.status = .modified; $0.added = 3; $0.removed = 2 },
        .with { $0.path = "logo.png"; $0.status = .modified; $0.binary = true },
    ]
    $0.added = 8
    $0.removed = 2
}

@Test func a4621_thePreviewUsesTheHostTotalsAndMarksPartialAndUnmeasuredChanges() throws {
    var diff = a4621List
    diff.cut = true
    diff.added = 53
    diff.skipped = [.with { $0.path = "huge" }]
    let preview = try #require(ChatChangesPreview(diff))
    #expect(preview.summary == "3 files listed · +53 −2")
    let caveats = preview.notes.joined(separator: " ")
    #expect(caveats.contains("beyond this list") && caveats.contains("exclude skipped") && caveats.contains("Binary"))
    let rows = preview.files.map(ChatChangesPreview.Row.init)
    #expect(rows[0].file.folder == "app" && rows[0].file.name == "New.swift" && rows[0].tag == "New")
    #expect(rows[0].green == 5 && rows[1].green == 3 && rows[1].counts == "+3 -2")
    #expect(rows[2].green == nil && rows[2].counts == "Binary")
    diff.files[1].clearRemoved()
    let unknown = try #require(ChatChangesPreview(diff))
    #expect(unknown.summary == "3 files listed" && unknown.notes.contains("Line totals unavailable."))
    #expect(ChatChangesPreview.Row(diff.files[1]).green == nil)
    #expect(ChatChangesPreview(BNWorkspaceDiff()) == nil)
}

@Test func a4621_movedBinaryAndUnusualNamesKeepTheirOwnMeaning() throws {
    var diff = BNWorkspaceDiff()
    diff.files = [.with { $0.status = .renamed; $0.oldPath = "old/name"; $0.path = "new/name"; $0.added = 0; $0.removed = 0 }]
    #expect(ChatChangesPreview(diff)?.summary == "+0 −0 in 1 file")
    let moved = ChatChangesPreview.Row(diff.files[0])
    #expect(moved.spoken.contains("Moved from old/name") && moved.green == nil)
    diff.files = [a4621List.files[2]]
    #expect(ChatChangesPreview(diff)?.summary == "1 file")
    diff.files[0].path = "dir/\u{202E}readme"
    #expect(ChatChangesPreview.Row(diff.files[0]).spoken == "Invalid path, Binary")
}

@MainActor @Test func a4621_expandingAndReplacingAListOnlyUsesTheCurrentWorkspaceRead() async throws {
    let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
    let app: NSObject = NSApplication.shared
    let before = app.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
    let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
    _ = app.perform(set, with: NSNumber(value: true), with: key)
    defer { _ = app.perform(set, with: NSNumber(value: before), with: key) }

    var git = Fixture.reviewSample().git
    git.linesAdded = 8
    git.linesRemoved = 2
    let answer = Shared(a4621List)
    try await withA35(git: git, answer: { command in
        if case .diffWorkspace = command.body { return .diff(answer.value) }
        return nil
    }) { bench in
        let pane = try #require(bench.chat.frontSlot?.pane)
        let draft = pane.composer.model.draft
        bench.chat.fileReview = bench.review
        bench.review.reviewChat = bench.chat
        var opened = [DrawerKind]()
        bench.review.openDrawer = { opened.append($0) }
        let settings = AppearanceSettings(defaults: MemoryDefaults())
        pane.list.appearanceSettings = settings
        settings.layout = .notion
        bench.window.refresh()

        @MainActor func heading() -> NSHostingView<ChatPageHeading>? {
            bench.layout()
            pane.layoutSubtreeIfNeeded()
            return find(pane, "chat.page") as? NSHostingView<ChatPageHeading>
        }
        @MainActor func node(_ id: String) -> AnyObject? {
            guard let root = heading() else { return nil }
            var stack: [AnyObject] = [root]
            var seen = Set<ObjectIdentifier>()
            while let item = stack.popLast() {
                guard seen.insert(ObjectIdentifier(item)).inserted else { continue }
                if item.accessibilityIdentifier?() == id { return item }
                stack += ((item.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
            }
            return nil
        }
        try await a35Until("the current workspace diff") { heading()?.rootView.page.review?.preview != nil }
        let view = try #require(heading())
        view.rootView.toggle()
        try await a35Until("the preview disclosure") { node("chat.page.preview") != nil }
        let closed = view.frame.height
        let button = try #require(node("chat.page.preview"))
        try #require(button.accessibilityPerformPress?() == true)
        try await a35Until("the first visible file") { node("chat.page.file.0") != nil }
        let first = try #require(node("chat.page.file.0"))
        #expect(first.accessibilityLabel?() == "app/New.swift, New on this branch, 5 added, 0 removed")
        #expect(view.frame.height > closed && view.frame.maxY <= pane.list.frame.minY)
        #expect(opened.isEmpty)
        let active = view.rootView
        try #require(first.accessibilityPerformPress?() == true)
        try await a35Until("the normal Changes route") { opened == [.changes] }
        #expect(await bench.commands { if case .diffWorkspace = $0 { true } else { nil } }.count == 1)
        #expect(await bench.commands { if case .diffFile = $0 { true } else { nil } }.isEmpty)

        answer.change { $0.files[0].path = "app/Other.swift" }
        bench.review.loadDiff()
        active.open(.changes)
        try await a35Until("new files despite identical counts") {
            heading()?.rootView.page.review?.preview?.files.first?.path == "app/Other.swift"
        }
        active.open(.changes)
        active.toggleFiles()
        #expect(opened == [.changes] && !view.rootView.showingFiles)
        view.rootView.open(.changes)
        #expect(opened == [.changes, .changes])
        view.rootView.toggleFiles()
        bench.layout()
        #expect(view.rootView.showingFiles)
        let second = view.rootView
        let selected = try #require(bench.review.selection())
        for key in ["mac", "branch"] {
            var other = selected
            if key == "mac" { other.hostID += "2" } else { other.workspace.branch += "-other" }
            bench.review.selection = { [other] in other }
            second.open(.changes)
            #expect(opened.count == 2)
        }
        bench.review.selection = { [weak bench] in bench?.window.work.selected }
        a35ChangeWork(bench) { work in
            if let i = work.workspaces.firstIndex(where: { $0.workspaceID == a35Workspace }) {
                work.workspaces[i].createdMs += 1
            }
        }
        second.open(.changes)
        #expect(heading()?.rootView.page.review?.preview == nil)
        #expect(opened.count == 2 && pane.composer.model.draft == draft)
        settings.layout = .classic
        #expect(heading() == nil)
    }
}

@MainActor @Test func a4621_aCompactPaneReturnsSpaceToTheListAndRetiresThePreview() throws {
    let pane = ChatPaneView()
    let review = ChatPageReview(visit: UUID(), connection: nil, git: nil, diff: a4621List, preview: ChatChangesPreview(a4621List))
    let page = ChatPageSummary(chat: .init(hostID: "host", workspaceID: "space", chatID: "chat"), projectID: "project",
                               face: nil, title: "Title", stage: "Active", agent: "Agent", review: review)
    let window = host(pane, size: NSSize(width: 336, height: 640))
    defer { window.close() }
    var opened = [DrawerKind]()
    pane.setPage(page, open: { _, drawer in opened.append(drawer) })
    pane.layoutSubtreeIfNeeded()
    let heading = try #require(find(pane, "chat.page") as? NSHostingView<ChatPageHeading>)
    heading.rootView.toggle()
    pane.layoutSubtreeIfNeeded()
    heading.rootView.toggleFiles()
    pane.layoutSubtreeIfNeeded()
    let active = heading.rootView
    #expect(active.showingFiles && heading.frame.maxY <= pane.list.frame.minY)
    pane.frame.size.height = pane.composer.preferredHeight + Theme.Chat.approvalButtonHeight
    pane.layoutSubtreeIfNeeded()
    active.open(.changes)
    #expect(heading.isHidden && pane.list.frame.height > 0 && opened.isEmpty)
    pane.frame.size.height = 640
    pane.layoutSubtreeIfNeeded()
    #expect(!heading.rootView.showingFiles)
}
