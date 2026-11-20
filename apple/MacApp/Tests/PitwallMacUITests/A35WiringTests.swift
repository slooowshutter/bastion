import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A35 (lead): the wiring of part 6 in the window. Each wire
// is checked from the action of a view to the command that the host got,
// and from an event of a stream to what the view shows. The host is in
// memory (`A35Support.swift`); `A35EngineTests.swift` runs a real engine.

private let scoreFight = Fixture.reviewFile

private func files(_ paths: [(String, PWFileGitState)], more: Bool = false) -> PWCommandResult.OneOf_Result {
    var list = PWFileList()
    list.entries = paths.map { path, state in
        var entry = PWFileEntry()
        entry.path = path
        entry.kind = .file
        entry.git = state
        return entry
    }
    list.more = more
    return .files(list)
}

private func diff(_ rows: [(String, String, UInt32, UInt32)], added: UInt64, removed: UInt64) -> PWCommandResult.OneOf_Result {
    var diff = PWWorkspaceDiff()
    diff.base = "origin/main"
    diff.added = added
    diff.removed = removed
    diff.files = rows.map { path, old, added, removed in
        var entry = PWDiffEntry()
        entry.path = path
        entry.oldPath = old
        entry.status = old.isEmpty ? .modified : .renamed
        entry.added = added
        entry.removed = removed
        return entry
    }
    return .diff(diff)
}

// MARK: - The window of the fixture

@MainActor @Test func a35_theFixtureWindowShowsEachDrawerOfDesign15() throws {
    // Card A920: each drawer is a tab of the dock, brought forward as
    // design 15's icon bar opened it.
    for kind in [DrawerKind.files, .changes, .checks] {
        let window = try FixtureDock.chat(drawer: kind)
        let root = window.root
        let png = try shoot(root, size: Theme.Metric.referenceSize, as: "a35-drawer-\(kind.rawValue).png")
        #expect(window.view.model.group(holding: kind.rawValue)?.active == kind.rawValue)
        let drawer = try #require(window.dock.panelView(kind.rawValue))
        let words = shownText(drawer)
        switch kind {
        case .files:
            // The tree holds the sample's files (the tab is lower than design 15's drawer: some are below its fold).
            let tree = try #require(find(drawer, FilesID.table)?.enclosingScrollView?.superview as? FilesDrawerView)
            let paths = tree.model.rows.map(\.id)
            #expect(paths.contains(Fixture.reviewFile) && paths.contains("AGENTS.md") && find(drawer, FilesID.filter) != nil)
            #expect(words.contains(".github"), "the first rows show")
        case .changes:
            #expect(words.contains("route.ts") && words.contains("tiedWith: number;"))
        case .checks:
            #expect(words.contains("Typecheck") && words.contains("iOS simulator build") && words.contains("running"))
        case .terminal, .tools: break
        }
        // The header: the counts of the diff and the pull request, in the title bar.
        #expect(text(reviewHeader(root), ChangesID.added) == "+32" && text(reviewHeader(root), ChangesID.removed) == "-4")
        #expect(text(root, PullRequestBarID.chip) == "PR #412")
        #expect(find(root, ReviewID.header)?.superview === root, "the parts are in the title bar")
        // The count of the changed files on the tab of Changes.
        #expect(window.dock.changesCount == 3 && window.view.panel("changes")?.aside == "3")
        #expect(strays(drawer).isEmpty, "\(strays(drawer))")
        #expect(inkShare(of: png, background: Theme.Color.bg) > 0.02)
    }
    // The window keeps its header parts and shows the count of the chats that wait.
    let window = try FixtureDock.chat()
    try shoot(window.root, size: Theme.Metric.referenceSize, as: "a35-chat.png")
    #expect(window.dock.unreadCount == 4, "needs you 1, unread 2, error 1")
    #expect(window.view.panel(DockWorkShell.panelID)?.aside == "4")
}

@MainActor @Test func a35_aDrawerKeepsItsBodyWhenTheModelOfTheShellChanges() throws {
    let window = try FixtureDock.chat(drawer: .files)
    let root = window.root
    let nsWindow = try #require(window.dock.window)
    let panel = try #require(window.dock.panelView("files"))
    let filter = try #require(find(root, FilesID.filter))
    #expect(nsWindow.makeFirstResponder(filter))
    // The model changes (card A921: its subtitle; design 15's rail went):
    // the window shows the new model.
    var model = window.shown
    model.subtitle += " again"
    window.dock.model = model
    root.layoutSubtreeIfNeeded()
    #expect(window.dock.panelView("files") === panel && find(root, FilesID.filter) === filter, "the same views")
    #expect(filter.window === nsWindow && (nsWindow.firstResponder as? NSView)?.isDescendant(of: filter) == true, "the filter keeps the keyboard")
    // Another drawer is another tab, and the terminal's tab has no body of the review.
    window.show(.terminal)
    let terminal = try #require(window.dock.panelView("term:t-tests"))
    #expect(window.view.model.group(holding: "term:t-tests")?.active == "term:t-tests")
    #expect(terminal !== panel && find(terminal, FilesID.filter) == nil)
}

@MainActor @Test func a35_aDrawerWithNothingToShowSaysWhatToDo() throws {
    // No workspace: the drawer says so and opens the list.
    let window = try FixtureDock.chat(drawer: .files)
    let root = window.root
    window.work.railClick(Fixture.chatWorkspaceID)
    window.show(.files)
    #expect(text(root, ReviewID.hintText) == "No workspace is open.")
    #expect(find(root, ReviewID.header) == nil)
    #expect(press(root, ReviewID.hintButton) && window.work.isListOpen)
    #expect(window.view.model.group(holding: DockWorkShell.panelID)?.active == DockWorkShell.panelID, "the list in front")
    try shoot(root, size: Theme.Metric.referenceSize, as: "a35-drawer-no-workspace.png")

    // A plain folder has no git: Changes says so and offers the files.
    let plain = try FixtureDock.work(drawer: .changes)
    plain.work.railClick(Fixture.workspaceID)
    plain.work.railClick("w-notes")
    plain.show(.changes)
    #expect(text(plain.root, ReviewID.hintText)?.contains("plain folder") == true)
    #expect(press(plain.root, ReviewID.hintButton))
    plain.root.layoutSubtreeIfNeeded()
    #expect(plain.view.model.group(holding: "files")?.active == "files", "Files in front")

    // A workspace that is being made.
    plain.work.railClick("w-lisbon")
    plain.show(.changes)
    #expect(text(plain.root, ReviewID.hintText)?.contains("is being set up") == true)
    #expect(find(plain.root, ReviewID.hintButton)?.isHidden == true)

    // One whose setup failed: "Try again", as its bar has it.
    plain.work.railClick("w-osaka")
    plain.show(.changes)
    #expect(text(plain.root, ReviewID.hintText)?.contains("The setup of this workspace failed") == true)
    #expect(text(plain.root, ReviewID.hintButton) == "Try again" && isOn(plain.root, ReviewID.hintButton))
}

// MARK: - Files and the editor

@MainActor @Test func a35_theFilesDrawerListsEveryPageAndAFileOpensInThePeek() async throws {
    let content = Shared("export const a = 1;\n")
    let revision = Shared("r1")
    try await withA35(answer: { command in
        switch command.body {
        case .listFiles(let list):
            return list.after.isEmpty
                ? files([("AGENTS.md", .clean), ("web/a.ts", .modified)], more: true) : files([("web/b.ts", .untracked)])
        case .readFile(let read):
            return a35File(read.path, content.value, revision: revision.value, withData: read.maxBytes > 0)
        case .diffWorkspace: return diff([], added: 0, removed: 0)
        default: return nil
        }
    }) { bench in
        let root = bench.root
        #expect(await bench.commands { if case .listFiles(let list) = $0 { list } else { nil } }.isEmpty, "no list before the drawer opens")
        bench.window.show(.files)
        try await a35Until("the list of both pages") { bench.review.listing?.items.count == 3 }
        let lists = await bench.commands { if case .listFiles(let list) = $0 { list } else { nil } }
        #expect(lists.map(\.after) == ["", "web/a.ts"] && lists.allSatisfy { $0.workspaceID == a35Workspace })
        bench.layout()
        #expect(find(root, FilesID.row("AGENTS.md")) != nil && find(root, FilesID.row("web")) != nil)

        // A click on the folder opens it; a click on a file opens it (card
        // A920: in the editor, its tab with the chats; design 15's peek is gone).
        let view = try #require(find(root, FilesID.table)?.enclosingScrollView?.superview as? FilesDrawerView)
        view.activate(row: try #require(view.model.rows.firstIndex { $0.id == "web" }))
        #expect(view.model.rows.map(\.id) == ["web", "web/a.ts", "web/b.ts", "AGENTS.md"])
        view.activate(row: try #require(view.model.rows.firstIndex { $0.id == "web/a.ts" }))
        try await a35Until("the editor shows the file") { (find(root, ReviewID.editor) as? EditorView)?.text == content.value }
        let reads = await bench.commands { if case .readFile(let read) = $0 { read } else { nil } }
        #expect(reads.count == 1 && reads[0].path == "web/a.ts" && reads[0].workspaceID == a35Workspace && reads[0].offset == 0)
        #expect(reads[0].maxBytes == UInt32(Limits.fileReadMaxBytes))
        bench.layout()
        #expect(text(root, EditorID.path)?.contains("a.ts") == true && text(root, EditorID.state)?.contains("Home Mac") == true)
        #expect(view.model.selectedPath == "web/a.ts", "the tree marks the open file")
        let file = DockReviewHost.filePanelID("web/a.ts")
        #expect(bench.window.view.model.group(holding: file)?.active == file, "the file's tab is in front")
        try shoot(root, size: Theme.Metric.referenceSize, as: "a35-file.png")

        // The file changed on disk: the poll of the revision reads it again.
        content.value = "export const a = 2;\n"
        revision.value = "r2"
        bench.review.pollOpenFile()
        try await a35Until("the editor shows the new text") { (find(root, ReviewID.editor) as? EditorView)?.text == content.value }
        let polls = await bench.commands { if case .readFile(let read) = $0, read.maxBytes == 0 { read } else { nil } }
        #expect(polls.count == 1 && polls[0].path == "web/a.ts", "the poll asks for the revision only")

        // A second file takes the editor.
        bench.review.send(FilesDrawerAction.open("AGENTS.md"))
        try await a35Until("the second file") { text(root, EditorID.path)?.contains("AGENTS.md") == true }
    }
}

@MainActor @Test func a35_theEditorSavesWithTheRevisionAndShowsAConflict() async throws {
    let disk = Shared((text: "one\r\ntwo\r\n", revision: "r1"))
    let refuse = Shared(false)
    try await withA35(answer: { command in
        switch command.body {
        case .readFile(let read): return a35File(read.path, disk.value.text, revision: disk.value.revision, withData: read.maxBytes > 0)
        case .writeFile(let write):
            if refuse.value || write.baseRevision != disk.value.revision {
                return a35File(write.path, "", revision: disk.value.revision, written: false, withData: false)
            }
            disk.value = (String(decoding: write.data, as: UTF8.self), "r\(write.data.count)")
            return a35File(write.path, "", revision: disk.value.revision, written: true, withData: false)
        case .listFiles: return files([("notes.txt", .modified)])
        case .diffWorkspace: return diff([], added: 0, removed: 0)
        default: return nil
        }
    }) { bench in
        let root = bench.root
        // Card A920: the file opens in the editor, its tab in front with the chats (design 15's peek and its "Open full" are gone).
        bench.review.openFile("notes.txt", line: nil)
        try await a35Until("the editor has the file") { (find(root, ReviewID.editor) as? EditorView)?.text == "one\ntwo\n" }
        bench.layout()
        let editor = try #require(find(root, ReviewID.editor) as? EditorView)
        let tab = DockReviewHost.filePanelID("notes.txt")
        #expect(bench.window.view.model.group(holding: tab)?.active == tab)
        #expect(bench.window.view.model.group(holding: tab)?.id == bench.window.view.model.group(holding: "chat:\(Fixture.chatIDs[0])")?.id, "with the chats")
        #expect(editor.text == "one\ntwo\n" && text(root, EditorID.path)?.contains("notes.txt") == true)
        let reads = await bench.commands { if case .readFile(let read) = $0 { read } else { nil } }
        #expect(reads.count == 1, "the file is read once")
        try shoot(root, size: Theme.Metric.referenceSize, as: "a35-editor.png")

        // A save writes the bytes with the line ends of the file and the revision that was read.
        try a35Type(editor, "one\ntwo\nthree\n")
        #expect(bench.review.editorIsDirty)
        #expect(press(root, EditorID.save))
        try await a35Until("the save is written") { editor.model.document?.revision == disk.value.revision && disk.value.revision != "r1" }
        var writes = await bench.commands { if case .writeFile(let write) = $0 { write } else { nil } }
        #expect(writes.count == 1 && writes[0].path == "notes.txt" && writes[0].workspaceID == a35Workspace)
        #expect(writes[0].baseRevision == "r1" && !writes[0].create && String(decoding: writes[0].data, as: UTF8.self) == "one\r\ntwo\r\nthree\r\n")
        #expect(!editor.model.isSaving && editor.model.conflict == nil && editor.model.error.isEmpty && !bench.review.editorIsDirty)
        #expect(editor.text == "one\ntwo\nthree\n")

        // An agent writes the file. The owner has typed: the editor says "changed on disk" and keeps his text.
        let saved = disk.value.revision
        disk.value = ("theirs\r\n", "r-agent")
        try a35Type(editor, "mine\n")
        bench.review.pollOpenFile()
        try await a35Until("the editor says that the disk changed") { editor.model.diskChanged }
        #expect(editor.model.document?.revision == saved && editor.text == "mine\n", "the text of the owner is not replaced")

        // His save answers `written` false: both texts show.
        #expect(press(root, EditorID.save))
        try await a35Until("the conflict shows") { editor.model.conflict != nil }
        #expect(editor.model.conflict == EditorModel.Conflict(theirs: "theirs\n", revision: "r-agent"))
        writes = await bench.commands { if case .writeFile(let write) = $0 { write } else { nil } }
        #expect(writes.count == 2 && writes[1].baseRevision == saved && disk.value.text == "theirs\r\n", "nothing was written")
        bench.layout()
        try shoot(root, size: Theme.Metric.referenceSize, as: "a35-editor-conflict.png")

        // "Keep mine" writes again with the revision of theirs.
        #expect(press(root, EditorID.keepMine))
        try await a35Until("mine is written") { disk.value.text == "mine\r\n" }
        try await a35Until("the conflict is gone") { editor.model.conflict == nil && !editor.model.isSaving }
        writes = await bench.commands { if case .writeFile(let write) = $0 { write } else { nil } }
        #expect(writes.count == 3 && writes[2].baseRevision == "r-agent" && !bench.review.editorIsDirty)

        // "Take theirs" reads the file again.
        disk.value = ("again\r\n", "r-again")
        refuse.value = true
        try a35Type(editor, "x\n")
        #expect(press(root, EditorID.save))
        try await a35Until("a second conflict") { editor.model.conflict != nil }
        #expect(press(root, EditorID.takeTheirs))
        try await a35Until("theirs is the document") { editor.model.document?.text == "again\n" && editor.model.conflict == nil }
        #expect(editor.text == "again\n")

        // A host that fails says why, and the text stays.
        await bench.host.set(answer: { command in
            if case .writeFile = command.body { return a35Error(.failedPrecondition, "the workspace is not ready") }
            return nil
        })
        try a35Type(editor, "kept\n")
        #expect(press(root, EditorID.save))
        try await a35Until("the error shows") { editor.model.error == "Not saved: the workspace is not ready" }
        #expect(editor.text == "kept\n" && bench.review.editorIsDirty)

        // The close button asks before the text is dropped, and gives the chat back.
        var asked: [String] = []
        bench.review.confirmDiscard = { path in
            asked.append(path)
            return asked.count > 1
        }
        #expect(press(root, EditorID.close))
        #expect(find(root, ReviewID.editor) != nil, "\"Keep editing\": the editor stays")
        #expect(press(root, EditorID.close))
        #expect(find(root, ReviewID.editor) == nil && asked == ["notes.txt", "notes.txt"])
    }
}

// MARK: - Changes

@MainActor @Test func a35_theDiffFillsTheHeaderAndTheChangesDrawer() async throws {
    let rows = Shared<[(String, String, UInt32, UInt32)]>([("web/new.ts", "web/old.ts", 5, 2), ("web/z.ts", "", 1200, 0)])
    try await withA35(answer: { command in
        switch command.body {
        case .diffWorkspace:
            let now = rows.value
            return diff(now, added: now.map { UInt64($0.2) }.reduce(0, +), removed: now.map { UInt64($0.3) }.reduce(0, +))
        case .diffFile(let file):
            var answer = PWFileDiff()
            answer.path = file.path
            answer.text = "@@ -3,2 +3,3 @@ head\n context\n+added \(file.path)\n last\n"
            return .fileDiff(answer)
        case .readFile(let read): return a35File(read.path, "1\n2\n3\n4\n5\n", revision: "r1", withData: read.maxBytes > 0)
        case .listFiles: return files([("web/new.ts", .renamed)])
        default: return nil
        }
    }) { bench in
        let root = bench.root
        // Card A961: while the Changes drawer shows, the review reads the diff again every `listPollInterval`
        // (CONTRACTS-6.md 4.3, proved by the tests of A917 and A918). Under the whole suite the steps below
        // took longer than that, and the poll's diff counted as the turn's: here it never comes, so each diff
        // counted is one that this test asks for.
        bench.review.listPollInterval = .infinity
        // The counts are read when the workspace shows, with no drawer open.
        try await a35Until("the counts of the header") { text(reviewHeader(root), ChangesID.added) == "+1.2k" }
        #expect(text(reviewHeader(root), ChangesID.removed) == "-2" && bench.window.dock.changesCount == 2)
        let asked = await bench.commands { if case .diffWorkspace(let diff) = $0 { diff } else { nil } }
        #expect(asked.count == 1 && asked[0].workspaceID == a35Workspace)
        #expect(await bench.commands { if case .diffFile(let file) = $0 { file } else { nil } }.isEmpty, "no diff of a file before the drawer opens")

        // The drawer: the list, and the diff of the first file with its old path.
        bench.window.show(.changes)
        try await a35Until("the diff of the first file") { shownText(bench.window.dock.panelView("changes")).contains("added web/new.ts") }
        var fileDiffs = await bench.commands { if case .diffFile(let file) = $0 { file } else { nil } }
        #expect(fileDiffs.last?.path == "web/new.ts" && fileDiffs.last?.oldPath == "web/old.ts" && fileDiffs.last?.workspaceID == a35Workspace)
        #expect(bench.window.view.panel("changes")?.aside == "2", "2 files")

        // A click on the other file asks for its diff.
        #expect(press(root, ChangesID.file("web/z.ts")))
        try await a35Until("the diff of the second file") { shownText(bench.window.dock.panelView("changes")).contains("added web/z.ts") }
        fileDiffs = await bench.commands { if case .diffFile(let file) = $0 { file } else { nil } }
        #expect(fileDiffs.last?.path == "web/z.ts" && fileDiffs.last?.oldPath == "")

        // A click on a line of the diff opens the file at that line (card
        // A920: in the editor, design 15's peek is gone).
        let view = try #require(find(root, ChangesID.diff)?.enclosingScrollView?.superview as? ChangesDrawerView)
        view.activateDiffRow(2)
        try await a35Until("the editor at line 4") { (find(root, EditorID.code) as? CodeView)?.cursorLine == 4 }
        #expect(text(root, EditorID.path)?.contains("z.ts") == true)
        let reads = await bench.commands { if case .readFile(let read) = $0 { read } else { nil } }
        #expect(reads.last?.path == "web/z.ts")
        (find(root, ReviewID.editor) as? EditorView)?.onAction?(.close)

        // The end of a turn that edited files reads the diff again; one that did not edit does not.
        let before = await bench.commands { if case .diffWorkspace(let diff) = $0 { diff } else { nil } }.count
        rows.value = [("web/z.ts", "", 7, 1)]
        var chat = PWChat()
        chat.chatID = Fixture.chatIDs[0]
        chat.workspaceID = a35Workspace
        try await a35Until("the chat is watched") { await bench.host.subscribed.contains("session:\(Fixture.chatIDs[0])") }
        await bench.host.resetSession(chat)
        func event(_ seq: UInt64, turn: String, _ body: PWAgentEvent.OneOf_Body) -> PWAgentEvent {
            var event = PWAgentEvent()
            event.seq = seq
            event.turnID = turn
            event.body = body
            return event
        }
        var read = PWItemCompleted()
        read.item.itemID = "i1"
        read.item.kind = .toolCall
        read.item.toolKind = .read
        await bench.host.sendSession(event(1, turn: "t1", .itemCompleted(read)), of: chat.chatID)
        await bench.host.sendSession(event(2, turn: "t1", .turnCompleted(PWTurnCompleted())), of: chat.chatID)
        var edit = PWItemCompleted()
        edit.item.itemID = "i2"
        edit.item.kind = .toolCall
        edit.item.toolKind = .edit
        await bench.host.sendSession(event(3, turn: "t2", .itemCompleted(edit)), of: chat.chatID)
        try await a35Until("the events came") { bench.chat.model?.state.lastSeq == 3 }
        #expect(await bench.commands { if case .diffWorkspace(let diff) = $0 { diff } else { nil } }.count == before, "not at each call, and not for a turn that only read")
        await bench.host.sendSession(event(4, turn: "t2", .turnCompleted(PWTurnCompleted())), of: chat.chatID)
        try await a35Until("the diff is read again") { text(reviewHeader(root), ChangesID.added) == "+7" }
        #expect(await bench.commands { if case .diffWorkspace(let diff) = $0 { diff } else { nil } }.count == before + 1, "once, for the turn that edited")
        #expect(bench.window.dock.changesCount == 1 && bench.window.view.panel("changes")?.aside == "1", "1 file")
    }
}

// MARK: - The git: stream, the pull request, the push and the checks

private func gitState(unpushed: UInt32 = 0, behind: UInt32 = 0, pullRequest: PWPullRequest? = nil, prError: String = "") -> PWGitState {
    var state = PWGitState()
    state.branch = "bern/standings-tie-break"
    state.unpushed = unpushed
    state.ahead = unpushed
    state.behind = behind
    state.prError = prError
    if let pullRequest { state.pullRequest = pullRequest }
    return state
}

private func pullRequest(_ number: UInt32, _ state: PWPullRequestState = .open, checks: [(String, PWCheckState, String)] = []) -> PWPullRequest {
    var pullRequest = PWPullRequest()
    pullRequest.number = number
    pullRequest.url = "https://github.com/fitfight/fitfight/pull/\(number)"
    pullRequest.state = state
    pullRequest.checks = checks.map { name, state, url in
        var check = PWCheck()
        check.name = name
        check.state = state
        check.url = url
        return check
    }
    pullRequest.checksPassed = UInt32(checks.filter { $0.1 == .passed }.count)
    pullRequest.checksFailed = UInt32(checks.filter { $0.1 == .failed }.count)
    pullRequest.checksPending = UInt32(checks.filter { $0.1 == .pending }.count)
    return pullRequest
}

@MainActor @Test func a35_theGitStreamFillsTheHeaderAndPushOffersForceOnlyWhenOriginMoved() async throws {
    let pushAnswer = Shared<PWCommandResult.OneOf_Result?>(a35Error(.failedPrecondition, ReviewController.originMoved))
    try await withA35(git: gitState(unpushed: 2), answer: { command in
        switch command.body {
        case .pushBranch: return pushAnswer.value
        case .diffWorkspace: return diff([], added: 0, removed: 0)
        default: return nil
        }
    }) { bench in
        let root = bench.root
        // The workspace on the screen is watched on its `git:` stream.
        try await a35Until("the stream is subscribed") { await bench.host.subscribed.contains("git:\(a35Workspace)") }
        try await a35Until("Push shows") { isShown(root, PullRequestBarID.push) }
        #expect(isShown(root, PullRequestBarID.create), "a GitHub origin and a login: Open PR")
        #expect(find(root, PullRequestBarID.chip)?.isHidden != false)

        // "Push": no force. Origin moved: the confirmation of a push with force.
        #expect(press(root, PullRequestBarID.push))
        try await a35Until("the confirmation shows") { find(root, ForcePushID.push) != nil }
        var pushes = await bench.commands { if case .pushBranch(let push) = $0 { push } else { nil } }
        #expect(pushes.count == 1 && !pushes[0].force && pushes[0].workspaceID == a35Workspace)
        #expect(text(root, ForcePushID.branch)?.contains("bern/standings-tie-break") == true && bench.review.hasSheet)
        bench.layout()
        try shoot(root, size: Theme.Metric.referenceSize, as: "a35-force-push.png")

        // "Push with force": `force` true. It works: the sheet closes and the button goes.
        pushAnswer.value = .pullRequest(pullRequest(7))
        #expect(press(root, ForcePushID.push))
        try await a35Until("the push with force is done") { !bench.review.hasSheet }
        pushes = await bench.commands { if case .pushBranch(let push) = $0 { push } else { nil } }
        #expect(pushes.count == 2 && pushes[1].force)
        #expect(find(root, WorkShellID.sheet) == nil)
        #expect(text(root, PullRequestBarID.chip) == "PR #7" && !isShown(root, PullRequestBarID.push), "the answer of the push shows at once")

        // Any other refusal is no offer of force: it is said, with its text.
        await bench.host.sendGit(gitState(unpushed: 1), of: a35Workspace)
        try await a35Until("Push shows again") { isShown(root, PullRequestBarID.push) }
        pushAnswer.value = a35Error(.failedPrecondition, "this project has no GitHub origin")
        #expect(press(root, PullRequestBarID.push))
        try await a35Until("the refusal shows") { bench.chat.lastError == "The push failed: this project has no GitHub origin" }
        #expect(!bench.review.hasSheet && find(root, ForcePushID.push) == nil)
        #expect(isShown(root, PullRequestBarID.error))

        // The stream: a pull request, behind, and an error of the ask.
        await bench.host.sendGit(
            gitState(behind: 3, pullRequest: pullRequest(412, .draft, checks: [("ci / test", .failed, "https://ci.example/1"), ("lint", .passed, "http://plain.example/2")])),
            of: a35Workspace)
        try await a35Until("the chip of the pull request") { text(root, PullRequestBarID.chip) == "PR #412" }
        #expect(close((find(root, PullRequestBarID.chip) as? NSButton)?.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, Theme.Color.soft), "a draft is soft")
        #expect(text(root, BehindID.text) == "Behind origin/main by 3" && isShown(root, BehindID.rebase))
        #expect(!isShown(root, PullRequestBarID.push) && !isShown(root, PullRequestBarID.create))
        bench.layout()
        #expect(cutLabels(try #require(find(root, ReviewID.header))).isEmpty)

        // A click on the chip opens its address.
        #expect(press(root, PullRequestBarID.chip))
        #expect(bench.opened == [URL(string: "https://github.com/fitfight/fitfight/pull/412")])

        // The Checks drawer: the checks of the stream; only an https address opens.
        bench.window.show(.checks)
        bench.layout()
        #expect(bench.window.view.panel("checks")?.aside == "1/2", "1 of 2 passed")
        #expect(text(root, ChecksID.word("ci / test")) == "failed" && text(root, ChecksID.word("lint")) == "passed")
        #expect(press(root, ChecksID.row("ci / test")))
        #expect(bench.opened.last == URL(string: "https://ci.example/1"))
        let count = bench.opened.count
        bench.review.send(ChecksDrawerAction.openURL("http://plain.example/2"))
        bench.review.send(ChecksDrawerAction.openURL("file:///etc/passwd"))
        #expect(bench.opened.count == count, "no other scheme opens")

        // The stream ends for another workspace when the selection changes.
        bench.window.work.railClick("ws-strava")
        try await a35Until("the old stream is let go") { await bench.host.unsubscribed.contains("git:\(a35Workspace)") }
        try await a35Until("the new stream is watched") { await bench.host.subscribed.contains("git:ws-strava") }
        #expect(find(root, PullRequestBarID.chip)?.isHidden != false, "the state of the workspace before does not show")
    }
}

@MainActor @Test func a35_openPRShowsTheSheetAndCreateSendsWhatTheOwnerWrote() async throws {
    let answer = Shared<PWCommandResult.OneOf_Result?>(a35Error(.failedPrecondition, "the branch has no commit to propose"))
    try await withA35(drawer: .checks, git: gitState(unpushed: 1), answer: { command in
        switch command.body {
        case .createPullRequest: return answer.value
        case .listFiles: return files([("a.ts", .modified), ("b.ts", .untracked), ("c.ts", .clean), (".env", .ignored)])
        case .diffWorkspace: return diff([], added: 0, removed: 0)
        default: return nil
        }
    }) { bench in
        let root = bench.root
        // The Checks drawer of a branch with no pull request offers to make one.
        try await a35Until("the drawer offers a pull request") { text(root, ReviewID.hintText) == "This branch has no pull request." }
        #expect(press(root, ReviewID.hintButton))
        try await a35Until("the sheet counts the files that are not committed") { bench.review.pullRequestSheet?.uncommitted == 2 }
        bench.layout()
        // The title of the newest chat, and the titles of the chats in the body.
        #expect((find(root, PullRequestSheetID.title) as? NSTextField)?.stringValue == "Tie badge copy")
        let body = try #require(find(root, PullRequestSheetID.body) as? NSTextView)
        #expect(body.string == "Made with Pitwall.\n\n- `Tie badge copy`\n- `Review before merge`\n- `Tie-break rule`")
        #expect(text(root, PullRequestSheetID.branches) == "bern/standings-tie-break into main")
        #expect(text(root, PullRequestSheetID.uncommitted) == PullRequestDraft.uncommittedText(2))
        try shoot(root, size: Theme.Metric.referenceSize, as: "a35-pr-sheet.png")

        // The owner edits, and "Create" sends his text.
        let title = try #require(find(root, PullRequestSheetID.title) as? NSTextField)
        title.stringValue = "  Ties share a rank "
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: title)
        #expect(press(root, PullRequestSheetID.draft))
        #expect(press(root, PullRequestSheetID.create))
        try await a35Until("the refusal shows in the sheet") { text(root, PullRequestSheetID.problem) == "the branch has no commit to propose" }
        var creates = await bench.commands { if case .createPullRequest(let create) = $0 { create } else { nil } }
        #expect(creates.count == 1 && creates[0].title == "Ties share a rank" && creates[0].draft && creates[0].workspaceID == a35Workspace)
        #expect(creates[0].body == body.string)
        #expect((find(root, PullRequestSheetID.title) as? NSTextField)?.stringValue == "  Ties share a rank ", "what the owner wrote stays")

        // It works: the sheet closes and the chip shows before the stream says so.
        answer.value = .pullRequest(pullRequest(9, .draft))
        #expect(press(root, PullRequestSheetID.create))
        try await a35Until("the sheet closes") { !bench.review.hasSheet }
        creates = await bench.commands { if case .createPullRequest(let create) = $0 { create } else { nil } }
        #expect(creates.count == 2 && find(root, WorkShellID.sheet) == nil)
        #expect(text(root, PullRequestBarID.chip) == "PR #9")
        #expect(text(root, ChecksID.empty) == "This pull request has no check.")
    }
}

// MARK: - Behind and Rebase

@MainActor @Test func a35_rebaseSendsItsFixedPromptToTheChatOnTheScreen() async throws {
    try await withA35(git: gitState(behind: 2), answer: { command in
        switch command.body {
        case .sendPrompt(let send):
            var status = PWPromptStatus()
            status.promptID = send.promptID
            return .prompt(status)
        case .createChat(let create):
            var chat = PWChat()
            chat.chatID = "chat-made"
            chat.workspaceID = create.workspaceID
            chat.createdMs = 99
            return .chat(chat)
        case .diffWorkspace: return diff([], added: 0, removed: 0)
        default: return nil
        }
    }) { bench in
        let root = bench.root
        try await a35Until("Behind shows") { text(root, BehindID.text) == "Behind origin/main by 2" }
        #expect(press(root, BehindID.rebase))
        try await a35Until("the prompt was sent") { await bench.commands { if case .sendPrompt(let send) = $0 { send } else { nil } }.count == 1 }
        let sent = await bench.commands { if case .sendPrompt(let send) = $0 { send } else { nil } }
        #expect(sent[0].chatID == Fixture.chatIDs[0] && sent[0].blocks.map(\.text) == [Rebase.prompt(base: "origin/main")])
        #expect(sent[0].blocks[0].text == "Rebase this branch on origin/main. Fetch first. Resolve every conflict so that the work of both sides stays, then run the tests and tell me what changed. Do not push.")
        #expect(await bench.commands { if case .createChat(let create) = $0 { create } else { nil } }.isEmpty)
    }
}

// MARK: - The account of a chat

@MainActor @Test func a35_theAccountPickerAsksFirstAndTheLimitLineChangesTheAccountAndStartsAgain() async throws {
    let refuse = Shared(true)
    try await withA35(answer: { command in
        switch command.body {
        case .updateChat(let update):
            if refuse.value { return a35Error(.failedPrecondition, "account Claude Max 2 is not logged in on this host") }
            var chat = PWChat()
            chat.chatID = update.chatID
            chat.account = update.account
            return .chat(chat)
        case .diffWorkspace: return diff([], added: 0, removed: 0)
        default: return nil
        }
    }) { bench in
        let root = bench.root
        var record = PWChat()
        record.chatID = Fixture.chatIDs[0]
        record.workspaceID = a35Workspace
        record.agent = "claude"
        record.account = "Claude Max 1"
        record.title = "Tie-break rule"
        record.model = "opus"
        record.createdMs = 1
        // The chat runs under an account of its organization: the pill shows.
        await bench.host.sendHost(.chatUpserted(record))
        // The fixture has its own list of chats: the record comes with the stream of the chat.
        try await a35Until("the chat is watched") { await bench.host.subscribed.contains("session:\(record.chatID)") }
        bench.chat.sampleState = { _ in nil }
        await bench.host.resetSession(record)
        try await a35Until("the stream started") { bench.chat.model?.state.chat.account == "Claude Max 1" }
        bench.chat.render()
        bench.layout()
        // The accounts of the organization "Fitfight" for `claude`.
        let composer = try #require(find(root, ChatShellID.pane)).subviews.compactMap { $0 as? ComposerView }.first
        // The list of the fixture has the chat on the default account "a".
        #expect(composer?.model.accounts == ["a", "Claude Max 1", "Claude Max 2"] && composer?.model.account == "a")
        #expect(isShown(root, ComposerID.account))

        // A choice of the picker: the confirmation, with the costs. Nothing is sent yet.
        bench.chat.send(ComposerAction.pickAccount("Claude Max 2"))
        bench.layout()
        #expect(bench.chat.hasSheet && text(root, AccountChangeID.text)?.contains("Claude Max 2") == true)
        #expect(text(root, AccountChangeID.cost(0))?.hasSuffix(ChatAccounts.costs[0]) == true)
        #expect(await bench.commands { if case .updateChat(let update) = $0 { update } else { nil } }.isEmpty)
        try shoot(root, size: Theme.Metric.referenceSize, as: "a35-account-change.png")

        // "Continue": `update_chat` with the account. The host refuses: the sheet says why.
        #expect(press(root, AccountChangeID.confirm))
        try await a35Until("the refusal shows") { text(root, AccountChangeID.problem)?.contains("is not logged in on this host") == true }
        var updates = await bench.commands { if case .updateChat(let update) = $0 { update } else { nil } }
        #expect(updates.count == 1 && updates[0].chatID == record.chatID && updates[0].account == "Claude Max 2" && updates[0].hasAccount)
        #expect(!updates[0].hasTitle && !updates[0].hasModel && !updates[0].hasEffort)
        refuse.value = false
        #expect(press(root, AccountChangeID.confirm))
        try await a35Until("the sheet closes") { !bench.chat.hasSheet }
        #expect(find(root, WorkShellID.sheet) == nil)
        // Cancel sends nothing.
        bench.chat.send(ComposerAction.pickAccount("Claude Max 2"))
        #expect(press(root, AccountChangeID.cancel) && !bench.chat.hasSheet)
        updates = await bench.commands { if case .updateChat(let update) = $0 { update } else { nil } }
        #expect(updates.count == 2)

        // The chat waits at a limit: the line above the composer, with its buttons.
        var changed = PWSessionStateChanged()
        changed.state = .limitWait
        var event = PWAgentEvent()
        event.seq = 1
        event.turnID = "t1"
        event.body = .sessionState(changed)
        await bench.host.sendSession(event, of: record.chatID)
        try await a35Until("the limit line shows") { find(root, LimitWaitID.text) != nil }
        bench.layout()
        #expect(text(root, LimitWaitID.text) == "Account a is at its limit. The time of its reset is not known.")
        #expect(isOn(root, LimitWaitID.continueOn("Claude Max 1")))
        #expect(isOn(root, LimitWaitID.continueOn("Claude Max 2")) && isOn(root, LimitWaitID.wait))
        let line = topFrame(try #require(find(root, LimitWaitID.text)?.superview), in: root)
        let box = topFrame(try #require(find(root, ComposerID.box)), in: root)
        #expect(line.maxY <= box.minY && line.width == box.width, "above the composer, as wide as its box")
        try shoot(root, size: Theme.Metric.referenceSize, as: "a35-limit-wait.png")

        // "Continue on account": the change, then the turn again, in this order.
        #expect(press(root, LimitWaitID.continueOn("Claude Max 2")))
        try await a35Until("the turn starts again") { await bench.commands { if case .retryChat(let retry) = $0 { retry } else { nil } }.count == 1 }
        let order = await bench.host.commands.compactMap { command -> String? in
            switch command.body {
            case .updateChat(let update): return "update \(update.account)"
            case .retryChat(let retry): return "retry \(retry.chatID)"
            default: return nil
            }
        }
        #expect(order.suffix(2) == ["update Claude Max 2", "retry \(record.chatID)"])

        // "Wait" hides the line, and nothing starts.
        try await a35Until("the buttons are on again") { isOn(root, LimitWaitID.wait) }
        #expect(press(root, LimitWaitID.wait))
        bench.layout()
        #expect(find(root, LimitWaitID.text) == nil)
        #expect(await bench.commands { if case .retryChat(let retry) = $0 { retry } else { nil } }.count == 1)
    }
}

@MainActor @Test func a35_theOrganizationSettingSendsAccountChange() async throws {
    try await withA35 { bench in
        let root = bench.root
        bench.window.work.connection = { _ in bench.connection }
        bench.window.open(.organization)
        bench.layout()
        // "Change account at a limit" is in the sheet, on "Automatic".
        let menu = try #require(find(root, AccountChangeSettingID.menu) as? NSPopUpButton)
        #expect(menu.titleOfSelectedItem == "Automatic" && isShown(root, AccountChangeSettingID.label))
        try shoot(root, size: Theme.Metric.referenceSize, as: "a35-organization.png")
        #expect(strays(try #require(find(root, WorkShellID.sheet))).isEmpty)
        #expect(pickItem(menu.menu, "manual"))
        bench.layout()
        guard case .organizationSettings(let form, _) = bench.window.work.sheet else {
            Issue.record("the sheet is gone")
            return
        }
        #expect(form.organization.accountChange == "manual")
        #expect((find(root, AccountChangeSettingID.menu) as? NSPopUpButton)?.titleOfSelectedItem == "Manual")
        #expect(press(root, OrganizationSettingsID.save))
        try await a35Until("the organization was sent") { await bench.commands { if case .updateOrganization(let update) = $0 { update } else { nil } }.count == 1 }
        let sent = await bench.commands { if case .updateOrganization(let update) = $0 { update } else { nil } }
        #expect(sent[0].organization.accountChange == "manual" && sent[0].organization.organizationID == "o2")
    }
}

// MARK: - Ports

@MainActor @Test func a35_thePortsOfTheHostStreamAreLinksAndAClickForwardsThenOpensTheBrowser() async throws {
    try await withA35 { bench in
        let root = bench.root
        // The window gets the ports as `AppModel` does, from the `host` stream.
        var ports = PortsState()
        bench.review.ports = { _ in ports }
        var listening = PWWorkspacePorts()
        listening.workspaceID = a35Workspace
        listening.ports = [UInt32(3000), 5173].map { number in
            var port = PWListeningPort()
            port.port = number
            port.command = number == 3000 ? "next-server" : "vite"
            return port
        }
        var message = PWHostMessage()
        message.hostEvent.event = .workspacePorts(listening)
        #expect(PortsStore.reduce(&ports, message))
        bench.review.render()
        bench.layout()
        #expect(shownText(find(root, PortLinksID.link(3000))) == "localhost:3000" && shownText(find(root, PortLinksID.link(5173))) == "localhost:5173")

        // A port of this Mac needs no forward: the browser opens at once.
        #expect(press(root, PortLinksID.link(3000)))
        try await a35Until("the browser opens") { bench.opened == [URL(string: "http://localhost:3000")] }
        #expect(await bench.review.forwarder.forwards.isEmpty)

        // A port of a host on the tailnet: the forward with this device and its token, then the browser at the local port.
        var asked: [String] = []
        bench.review.forwardTarget = { hostID, workspaceID, port in
            asked.append("\(hostID) \(workspaceID) \(port)")
            return ForwardTarget(socketURL: URL(string: "ws://127.0.0.1:9/v1/socket")!, deviceID: "device-1", token: "token-1", workspaceID: workspaceID, port: port)
        }
        await bench.review.openPort(5173)
        let forwards = await bench.review.forwarder.forwards
        #expect(forwards.count == 1 && forwards[0].workspaceID == a35Workspace && forwards[0].port == 5173)
        #expect(asked == ["home \(a35Workspace) 5173"])
        let local = try #require(forwards.first?.localPort)
        #expect(bench.opened.last == URL(string: "http://localhost:\(local)"))
        bench.layout()
        #expect(shownText(find(root, PortLinksID.link(5173))) == "localhost:\(local)", "the link shows the port of the forward")
        try shoot(root, size: Theme.Metric.referenceSize, as: "a35-ports.png")

        // A second click opens the browser again, with no second forward.
        await bench.review.openPort(5173)
        #expect(await bench.review.forwarder.forwards.count == 1 && bench.opened.count == 3)

        // "Stop forwarding" closes it.
        bench.review.send(PortLinksAction.close(port: 5173))
        try await a35Until("the forward is closed") { await bench.review.forwarder.forwards.isEmpty }
        bench.layout()
        #expect(shownText(find(root, PortLinksID.link(5173))) == "localhost:5173")

        // The port stops listening: its link goes.
        listening.ports.removeLast()
        message.hostEvent.event = .workspacePorts(listening)
        PortsStore.reduce(&ports, message)
        bench.review.render()
        bench.layout()
        #expect(find(root, PortLinksID.link(5173)) == nil && find(root, PortLinksID.link(3000)) != nil)
    }
}

// MARK: - Usage

@MainActor @Test func a35_theUsageSheetAsksForWhatItsViewNeeds() async throws {
    try await withA35(answer: { command in
        switch command.body {
        case .usageQuery(let query):
            var report = PWUsageReport()
            var row = PWUsageRow()
            row.keys = query.groupBy.map { "\($0)" }
            row.output.value = 12
            row.output.reported = 1
            report.rows = [row]
            report.cut = true
            return .usageReport(report)
        case .limitHistory:
            var samples = PWLimitSamples()
            var sample = PWLimitSample()
            sample.tsMs = 5
            sample.account = "a"
            sample.window = "five_hour"
            sample.standardWindow = "session"
            sample.usedPercent = 61
            samples.samples = [sample]
            return .limitSamples(samples)
        case .diffWorkspace: return diff([], added: 0, removed: 0)
        default: return nil
        }
    }) { bench in
        let now = Date(timeIntervalSince1970: 1_794_493_380)
        let zone = try #require(TimeZone(secondsFromGMT: 3600))
        @MainActor func load(_ change: @MainActor (inout UsageSheetModel) -> Void) async -> UsageSheetModel {
            var model = UsageSheetModel()
            change(&model)
            return await UsageController.load(model, now: now, timeZone: zone, names: ["w1": "caracas"], connection: bench.connection)
        }
        @MainActor func queries() async -> [PWUsageQuery] { await bench.commands { if case .usageQuery(let query) = $0 { query } else { nil } } }
        @MainActor func histories() async -> [PWLimitHistory] { await bench.commands { if case .limitHistory(let history) = $0 { history } else { nil } } }

        // "Tokens" by model and day, the last 7 days: one `usage_query`, no limits.
        let tokens = await load { $0.split = .model }
        let to: UInt64 = 1_794_493_380_000
        #expect(tokens.toMs == to && tokens.fromMs == to - 7 * 86_400_000 && tokens.utcOffsetMinutes == 60)
        #expect(tokens.rows.count == 1 && tokens.rows[0].output == 12 && tokens.rows[0].inputNew == nil && tokens.cut && !tokens.isLoading)
        #expect(tokens.names == ["w1": "caracas"] && tokens.points.isEmpty && tokens.error.isEmpty)
        var asked = await queries()
        #expect(asked.count == 1 && asked[0].groupBy == [.day, .model] && asked[0].fromMs == tokens.fromMs && asked[0].toMs == to && asked[0].utcOffsetMinutes == 60)
        #expect(await histories().isEmpty)

        // "Limits": only `limit_history`, for the span of 24 hours.
        let limits = await load {
            $0.view = .limits
            $0.range = .day
        }
        #expect(limits.rows.isEmpty && limits.points == [LimitPoint(tsMs: 5, account: "a", window: "session", usedPercent: 61, trigger: "")])
        #expect(await queries().count == 1)
        let history = await histories()
        #expect(history.count == 1 && history[0].fromMs == to - 86_400_000 && history[0].toMs == to && history[0].account.isEmpty)

        // "Turns" and "Hours" ask both; "Tools" asks the keys of the tools.
        _ = await load { $0.view = .turns }
        _ = await load { $0.view = .tools }
        asked = await queries()
        #expect(asked.map(\.groupBy) == [[.day, .model], [.turn], [.tool, .source]])
        #expect(await histories().count == 2)

        // A refusal of the host is the error of the sheet.
        await bench.host.set(answer: { _ in a35Error(.invalidArgument, "the span is too long") })
        let failed = await load { _ in }
        #expect(failed.error == "the span is too long" && failed.rows.isEmpty && !failed.isLoading)

        // The menu item "Usage" (card A928): the Settings window opens at its Usage page, which asks the host
        // when it shows and fills from it. Nothing goes over the window.
        #expect(AppModel.usageIsBuilt)
        await bench.host.set(answer: { command in
            switch command.body {
            case .usageQuery:
                var report = PWUsageReport()
                for (day, tokens) in [("2026-11-10", UInt64(120_000)), ("2026-11-11", 340_000), ("2026-11-12", 210_000)] {
                    var row = PWUsageRow()
                    row.keys = [day]
                    row.turns = 4
                    row.inputNew.value = tokens / 4
                    row.inputNew.reported = 1
                    row.cacheRead.value = tokens / 2
                    row.cacheRead.reported = 1
                    row.output.value = tokens / 4
                    row.output.reported = 1
                    report.rows.append(row)
                }
                return .usageReport(report)
            default: return nil
            }
        })
        let usage = UsageController(shell: bench.window.dock)
        var opened: [SettingsPageID] = []
        usage.openPage = { opened.append($0) }
        usage.now = { now }
        usage.timeZone = zone
        usage.host = { ("home", bench.connection) }
        // "Usage" asks at once (card A928b): the ledger's tokens, and the summary's week by workspace.
        let start = await queries().count
        usage.open()
        #expect(opened == [.usage] && !usage.hasSheet && usage.model?.isLoading == true && find(bench.root, WorkShellID.sheet) == nil)
        try await a35Until("the usage has the rows of the host") {
            let count = await queries().count
            return usage.model?.rows.count == 3 && usage.model?.isLoading == false && count == start + 2
        }
        // The page shows and asks again, and draws the host's rows.
        let page = try a928UsagePage(usage)
        try await a35Until("the page has the rows of the host") {
            let count = await queries().count
            return usage.model?.rows.count == 3 && usage.model?.isLoading == false && count == start + 4
        }
        page.layoutSubtreeIfNeeded()
        #expect(find(page, UsageSheetID.chart) != nil)
        try shoot(page, size: page.bounds.size, as: "a35-usage.png")
        // A tab asks again, for the keys of that view.
        let before = await queries().count
        #expect(press(page, UsageSheetID.tab(.tools)))
        try await a35Until("the tools are asked") { await queries().count == before + 1 }
        #expect(await queries().last?.groupBy == [.tool, .source] && usage.model?.view == .tools)
        #expect(!usage.hasSheet && find(bench.root, WorkShellID.sheet) == nil)
    }
}

// MARK: - Round 2: what the checker's notes asked for

/// The app offers "Push with force" for one text of the host. The engine
/// has it as `pulls::ORIGIN_MOVED`: the two must be the same characters.
@Test func a35_theForceTextOfTheAppIsTheTextOfTheEngine() async throws {
    let source = try String(contentsOf: repoRoot.appendingPathComponent("engine/work/src/pulls.rs"), encoding: .utf8)
    let line = try #require(source.split(separator: "\n").first { $0.contains("pub const ORIGIN_MOVED: &str =") })
    let quoted = line.split(separator: "\"", omittingEmptySubsequences: false)
    #expect(quoted.count == 3, "one text in quotes on the line: \(line)")
    let engineText = await MainActor.run { ReviewController.originMoved }
    #expect(String(quoted[1]) == engineText)
}

@MainActor @Test func a35_aFileDeletedOnDiskCanBeSavedAsANewFileAndAFailedReadCanBeTriedAgain() async throws {
    let exists = Shared(true)
    let fails = Shared(false)
    try await withA35(answer: { command in
        switch command.body {
        case .readFile(let read):
            if fails.value { return a35Error(.internal, "the disk did not answer") }
            if !exists.value { return a35Error(.notFound, "no such file") }
            return a35File(read.path, "one\n", revision: "r1", withData: read.maxBytes > 0)
        case .writeFile(let write):
            if !write.create, !exists.value { return a35Error(.notFound, "no such file") }
            exists.value = true
            return a35File(write.path, "", revision: "r-new", written: true, withData: false)
        case .listFiles: return files([("notes.txt", .clean)])
        case .diffWorkspace: return diff([], added: 0, removed: 0)
        default: return nil
        }
    }) { bench in
        let root = bench.root
        // A read that fails: the editor, which has no document yet, says so
        // with "Try again" (card A920: design 15's peek, which said it too, is gone).
        fails.value = true
        bench.review.openEditor("notes.txt")
        let editor = try #require(find(root, ReviewID.editor) as? EditorView)
        try await a35Until("the editor says that the read failed") { editor.model.error == "The file was not read: the disk did not answer" }
        bench.layout()
        #expect(isOn(root, EditorID.reload) && text(root, EditorID.reload) == "Try again")
        fails.value = false
        #expect(press(root, EditorID.reload))
        try await a35Until("the editor has the file") { editor.text == "one\n" && editor.model.error.isEmpty }

        // An agent deletes the file while the owner edits it: a notice with two ways on.
        try a35Type(editor, "one\nmine\n")
        exists.value = false
        bench.review.pollOpenFile()
        try await a35Until("the editor says that the file is gone") { editor.model.deleted }
        bench.layout()
        #expect(text(root, EditorID.notice) == "This file was deleted on disk." && editor.text == "one\nmine\n")
        #expect(isOn(root, EditorID.saveAsNew) && isOn(root, EditorID.noticeClose))
        try shoot(root, size: Theme.Metric.referenceSize, as: "a35-editor-deleted.png")
        // No poll asks again while it is gone.
        let reads = await bench.commands { if case .readFile(let read) = $0 { read } else { nil } }.count
        bench.review.pollOpenFile()
        try await Task.sleep(for: .milliseconds(100))
        #expect(await bench.commands { if case .readFile(let read) = $0 { read } else { nil } }.count == reads)

        // "Save as new file" sends `create` with no revision.
        #expect(press(root, EditorID.saveAsNew))
        try await a35Until("the new file is written") { editor.model.document?.revision == "r-new" && !editor.model.deleted }
        let writes = await bench.commands { if case .writeFile(let write) = $0 { write } else { nil } }
        #expect(writes.count == 1 && writes[0].create && writes[0].baseRevision.isEmpty && String(decoding: writes[0].data, as: UTF8.self) == "one\nmine\n")
        #expect(!bench.review.editorIsDirty && find(root, EditorID.saveAsNew)?.isHiddenOrHasHiddenAncestor == true)
    }
}

@MainActor @Test func a35_noForwardForAHostWithNoTokenOrForAPortThatIsNotListed() async throws {
    try await withA35 { bench in
        let root = bench.root
        var ports = PortsState()
        bench.review.ports = { _ in ports }
        var listening = PWWorkspacePorts()
        listening.workspaceID = a35Workspace
        var port = PWListeningPort()
        port.port = 5173
        listening.ports = [port]
        var message = PWHostMessage()
        message.hostEvent.event = .workspacePorts(listening)
        PortsStore.reduce(&ports, message)
        bench.review.forwardTarget = { _, workspaceID, port in
            ForwardTarget(socketURL: URL(string: "ws://127.0.0.1:9/v1/socket")!, deviceID: "device-1", token: "", workspaceID: workspaceID, port: port)
        }
        bench.review.render()

        // A port that the host does not list for the workspace: nothing opens.
        await bench.review.openPort(8080)
        #expect(await bench.review.forwarder.forwards.isEmpty && bench.opened.isEmpty)

        // A host with no token: no forward and no browser, and the owner is told what to do.
        bench.review.forwardProblem = { _ in "Home Mac has no token on this Mac. Pair it again." }
        await bench.review.openPort(5173)
        #expect(await bench.review.forwarder.forwards.isEmpty && bench.opened.isEmpty)
        #expect(bench.chat.lastError == "Home Mac has no token on this Mac. Pair it again.")
        bench.layout()
        #expect(find(root, PortLinksID.link(5173))?.toolTip?.contains("Pair it again") == true)
    }
}

@MainActor @Test func a35_continueOnIsSentOnceAlsoAfterALookAtAnotherChat() async throws {
    try await withA35(answer: { command in
        switch command.body {
        case .updateChat(let update):
            var chat = PWChat()
            chat.chatID = update.chatID
            chat.account = update.account
            return .chat(chat)
        case .diffWorkspace: return diff([], added: 0, removed: 0)
        default: return nil
        }
    }) { bench in
        let root = bench.root
        let chatID = Fixture.chatIDs[0]
        var hosts = bench.review.hosts()
        for index in hosts.indices where hosts[index].chip.id == Fixture.workHostID {
            for chat in hosts[index].work.chats.indices where hosts[index].work.chats[chat].chatID == chatID {
                hosts[index].work.chats[chat].state = .limitWait
            }
        }
        let fixed = hosts
        bench.window.work.hosts = { fixed }
        bench.chat.hosts = { fixed }
        bench.review.hosts = { fixed }
        bench.chat.sampleState = { _ in nil }
        bench.window.work.changed()
        bench.layout()
        #expect(isOn(root, LimitWaitID.continueOn("Claude Max 1")))

        // The answer of the host waits. The owner looks at another chat and comes back.
        await bench.host.hold { if case .updateChat = $0.body { true } else { false } }
        #expect(press(root, LimitWaitID.continueOn("Claude Max 1")))
        try await a35Until("the change is at the host") { await bench.commands { if case .updateChat(let update) = $0 { update } else { nil } }.count == 1 }
        // What a click on a chat's tab sends (the dock's tab, design 15's chat tab).
        bench.chat.send(ChatTabsAction.select(Fixture.chatIDs[1]))
        bench.chat.send(ChatTabsAction.select(chatID))
        bench.layout()
        #expect(bench.chat.shown?.chatID == chatID)
        #expect(!isOn(root, LimitWaitID.continueOn("Claude Max 1")), "the choice is still on its way: its buttons are off")
        bench.chat.send(LimitWaitAction.continueOn(account: "Claude Max 1"))
        await bench.host.release()
        try await a35Until("the turn is asked again") { await bench.commands { if case .retryChat(let retry) = $0 { retry } else { nil } }.count == 1 }
        try await Task.sleep(for: .milliseconds(100))
        #expect(await bench.commands { if case .updateChat(let update) = $0 { update } else { nil } }.count == 1)
        #expect(await bench.commands { if case .retryChat(let retry) = $0 { retry } else { nil } }.count == 1)
    }
}

// MARK: - Round 3: archive, restore and delete

private func lost(_ path: String, _ why: PWLostWhy, bytes: UInt64 = 10) -> PWLostFile {
    var lost = PWLostFile()
    lost.path = path
    lost.why = why
    lost.bytes = bytes
    return lost
}

@MainActor @Test func a35_archiveShowsThePreviewAndSendsTheChoicesAndAResendIsANewCommand() async throws {
    let entries = Shared([lost("big.bin", .tooLarge, bytes: 1_073_741_824), lost("export.csv", .changedBytes), lost("logs/", .ignored)])
    let answer = Shared<PWCommandResult.OneOf_Result?>(a35Error(.failedPrecondition, ArchiveController.filesChanged))
    try await withA35(answer: { command in
        switch command.body {
        case .previewArchive:
            var preview = PWArchivePreview()
            preview.lost = entries.value
            preview.runningChats = [Fixture.chatIDs[1]]
            return .archivePreview(preview)
        case .archiveWorkspace: return answer.value
        case .diffWorkspace: return diff([], added: 0, removed: 0)
        default: return nil
        }
    }) { bench in
        let root = bench.root
        let archive = bench.window.archive
        #expect(archive.blocked == nil && AppModel.archiveIsBuilt)
        // The menu item: the sheet opens at once, and fills from `preview_archive`.
        archive.open()
        #expect(archive.hasSheet && bench.window.work.chatSheetIsOpen())
        bench.layout()
        #expect(text(root, ArchiveSheetID.heading) == "Archive Standings tie-break?" && isShown(root, ArchiveSheetID.loading))
        try await a35Until("the preview fills the sheet") { archive.sheet?.plan?.entries.count == 3 }
        bench.layout()
        let previews = await bench.commands { if case .previewArchive(let preview) = $0 { preview } else { nil } }
        #expect(previews.count == 1 && previews[0].workspaceID == a35Workspace)
        #expect(text(root, ArchiveSheetID.detail("export.csv"))?.hasPrefix("Git would change its bytes") == true)
        #expect(text(root, ArchiveSheetID.stops) == "This stops 1 chat that runs (Review before merge).")
        try shoot(root, size: Theme.Metric.referenceSize, as: "a35-archive-sheet.png")

        // A choice of a row, then "Archive": one choice for each entry.
        #expect(pickItem(menuOf(root, ArchiveSheetID.choice("logs/")), LostChoice.delete.rawValue))
        bench.layout()
        #expect(archive.sheet?.plan?.choice(for: "logs/") == .delete)
        // A file came after the preview: nothing was moved, the list is asked again, and the choice stays.
        entries.change { $0.append(lost("new.bin", .tooLarge)) }
        #expect(press(root, ArchiveSheetID.archive))
        try await a35Until("the list of now") { archive.sheet?.plan?.entries.count == 4 && archive.sheet?.isArchiving == false }
        bench.layout()
        var sent = await bench.host.commands.filter { if case .archiveWorkspace = $0.body { true } else { false } }
        #expect(sent.count == 1 && sent[0].archiveWorkspace.workspaceID == a35Workspace)
        #expect(sent[0].archiveWorkspace.choices.map(\.path) == ["big.bin", "export.csv", "logs/"])
        #expect(sent[0].archiveWorkspace.choices.map(\.choice) == [.keep, .keep, .delete])
        #expect(text(root, ArchiveSheetID.problem)?.hasPrefix("Files changed since this list was made.") == true)
        #expect(archive.sheet?.plan?.choice(for: "logs/") == .delete && archive.sheet?.plan?.choice(for: "new.bin") == .keep)
        #expect(await bench.commands { if case .previewArchive(let preview) = $0 { preview } else { nil } }.count == 2)

        // A step fails: the sheet stays with the reason, and "Archive" sends a new command.
        answer.value = a35Error(.toolFailed, "the checkpoint failed: nothing was archived")
        #expect(press(root, ArchiveSheetID.archive))
        try await a35Until("the failure shows") { archive.sheet?.error.hasPrefix("the checkpoint failed: nothing was archived") == true }
        bench.layout()
        #expect(isOn(root, ArchiveSheetID.archive) && isOn(root, ArchiveSheetID.cancel), "a next step: try again, or cancel")
        var done = PWWorkspace()
        done.workspaceID = a35Workspace
        done.state = .archived
        answer.value = .workspace(done)
        #expect(press(root, ArchiveSheetID.archive))
        try await a35Until("the sheet closes") { !archive.hasSheet }
        sent = await bench.host.commands.filter { if case .archiveWorkspace = $0.body { true } else { false } }
        #expect(sent.count == 3 && Set(sent.map(\.commandID)).count == 3, "each send has its own command_id (decision 33)")
        #expect(sent[2].archiveWorkspace.choices.count == 4)
        #expect(find(root, WorkShellID.sheet) == nil)
    }
}

@MainActor @Test func a35_theArchivedGroupRestoresAndDeletesAndAnArchiveThatStoppedCanGoOn() async throws {
    let restoreAnswer = Shared<PWCommandResult.OneOf_Result?>(a35Error(.failedPrecondition, "the branch has new commits since the archive: make a new workspace from it"))
    let deleteAnswer = Shared<PWCommandResult.OneOf_Result?>(a35Error(.invalidArgument, "the name does not match"))
    try await withA35(answer: { command in
        switch command.body {
        case .restoreWorkspace: return restoreAnswer.value
        case .deleteWorkspace: return deleteAnswer.value
        case .archiveWorkspace: return a35Error(.toolFailed, "git worktree remove failed")
        case .diffWorkspace: return diff([], added: 0, removed: 0)
        default: return nil
        }
    }) { bench in
        let root = bench.root
        let archive = bench.window.archive
        // The archived workspaces are not in the list: they are a group of their own.
        // Card A920: the dock's group (the end of its list, in the web's look,
        // `a919_`) sends what design 15's group under the list sent: its
        // buttons are the archive's actions here, and its rows the archive's.
        #expect(find(root, WorkID.row("ws-onboarding")) == nil)
        let archived = archive.rows(ofHost: Fixture.workHostID)
        #expect(archived.map(\.id) == ["ws-onboarding", "ws-push-tokens"], "the newest archive first")
        #expect(archived.map(\.name) == ["Onboarding copy", "Push token cleanup"] && archived.map(\.date) == ["9 Nov", "3 Oct"])

        // "Restore": the row says so while the host works; a refusal shows in the row.
        await bench.host.hold { if case .restoreWorkspace = $0.body { true } else { false } }
        archive.send(.restore("ws-onboarding"), onHost: Fixture.workHostID)
        try await a35Until("the restore is at the host") { await bench.commands { if case .restoreWorkspace(let restore) = $0 { restore } else { nil } }.count == 1 }
        #expect(archive.rows(ofHost: Fixture.workHostID).first?.state == .restoring)
        await bench.host.release()
        try await a35Until("the refusal shows in the row") { archive.rows(ofHost: Fixture.workHostID).first?.state == .failed("the branch has new commits since the archive: make a new workspace from it") }

        // It works the second time, as a new command: the window shows the workspace.
        var back = PWWorkspace()
        back.workspaceID = "ws-onboarding"
        back.state = .ready
        restoreAnswer.value = .workspace(back)
        archive.send(.restore("ws-onboarding"), onHost: Fixture.workHostID)
        try await a35Until("the second restore is done") { bench.window.work.selectedWorkspaceID == "ws-onboarding" }
        let restores = await bench.host.commands.filter { if case .restoreWorkspace = $0.body { true } else { false } }
        #expect(restores.count == 2 && restores[0].commandID != restores[1].commandID && restores[1].restoreWorkspace.workspaceID == "ws-onboarding")
        // What the `host` stream says after: it is ready, and in the list again.
        a35ChangeWork(bench) { work in
            for index in work.workspaces.indices where work.workspaces[index].workspaceID == "ws-onboarding" { work.workspaces[index].state = .ready }
        }
        #expect(bench.window.work.selected?.workspace.workspaceID == "ws-onboarding" && archive.rows(ofHost: Fixture.workHostID).map(\.id) == ["ws-push-tokens"])

        // "Delete" asks for the name first, and sends it.
        archive.send(.delete("ws-push-tokens"), onHost: Fixture.workHostID)
        bench.layout()
        #expect(archive.hasSheet && text(root, DeleteWorkspaceID.heading)?.contains("Push token cleanup") == true)
        #expect(!isOn(root, DeleteWorkspaceID.delete), "nothing is deleted before the name is typed")
        #expect(await bench.commands { if case .deleteWorkspace(let delete) = $0 { delete } else { nil } }.isEmpty)
        let field = try #require(find(root, DeleteWorkspaceID.name) as? NSTextField)
        field.stringValue = "Push token cleanup"
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
        try shoot(root, size: Theme.Metric.referenceSize, as: "a35-delete-sheet.png")
        #expect(press(root, DeleteWorkspaceID.delete))
        try await a35Until("the refusal shows in the sheet") { archive.deleteSheet?.error == "the name does not match" && archive.deleteSheet?.isDeleting == false }
        bench.layout()
        #expect(field.stringValue == "Push token cleanup" && isOn(root, DeleteWorkspaceID.delete), "the name stays, and Delete tries again")
        deleteAnswer.value = .done(PWDone())
        #expect(press(root, DeleteWorkspaceID.delete))
        try await a35Until("the sheet closes") { !archive.hasSheet }
        let deletes = await bench.host.commands.filter { if case .deleteWorkspace = $0.body { true } else { false } }
        #expect(deletes.count == 2 && deletes[0].commandID != deletes[1].commandID)
        #expect(deletes[1].deleteWorkspace.workspaceID == "ws-push-tokens" && deletes[1].deleteWorkspace.name == "Push token cleanup")

        // An archive that stopped at a step: the bar says so, with "Try again" and no "Discard".
        a35ChangeWork(bench) { work in
            for index in work.workspaces.indices where work.workspaces[index].workspaceID == "ws-onboarding" {
                work.workspaces[index].state = .archiving
                work.workspaces[index].error.message = "git worktree remove failed"
            }
        }
        #expect(text(root, WorkspaceBarID.text) == "The archive stopped: git worktree remove failed")
        #expect(find(root, WorkspaceBarID.discard) == nil && archive.blocked == nil)
        #expect(press(root, WorkspaceBarID.retry))
        try await a35Until("the archive is sent again") { await bench.commands { if case .archiveWorkspace(let archive) = $0 { archive } else { nil } }.count == 1 }
        let again = await bench.commands { if case .archiveWorkspace(let archive) = $0 { archive } else { nil } }
        #expect(again[0].workspaceID == "ws-onboarding")
        #expect(await bench.commands { if case .retryWorkspace(let retry) = $0 { retry } else { nil } }.isEmpty, "not the retry of a setup")
        // While it runs with no error: "Archiving…", and the menu item is off.
        a35ChangeWork(bench) { work in
            for index in work.workspaces.indices where work.workspaces[index].workspaceID == "ws-onboarding" { work.workspaces[index].error.message = "" }
        }
        #expect(text(root, WorkspaceBarID.text) == "Archiving…" && find(root, WorkspaceBarID.retry) == nil)
        #expect(archive.blocked == "This workspace is being archived.")
    }
}

/// The app reads one text of `archive_workspace`: the engine has it once.
@Test func a35_theFilesChangedTextOfTheAppIsTheTextOfTheEngine() async throws {
    let source = try String(contentsOf: repoRoot.appendingPathComponent("engine/work/src/archive.rs"), encoding: .utf8)
    let text = await MainActor.run { ArchiveController.filesChanged }
    #expect(source.contains("\"\(text)\""))
}
