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
    for kind in [DrawerKind.files, .changes, .checks] {
        let window = try Fixture.chatWindow(drawer: kind)
        let shell = window.shell
        _ = host(shell, size: Theme.Metric.referenceSize)
        let png = try shoot(shell, size: Theme.Metric.referenceSize, as: "a35-drawer-\(kind.rawValue).png")
        let drawer = try #require(find(shell, ShellID.drawer))
        #expect(find(drawer, ShellID.drawerEmptyText)?.isHidden != false, "the body of \(kind) is not the line of part 1")
        let words = shownText(drawer)
        switch kind {
        case .files:
            #expect(text(shell, ShellID.drawerMeta) == "fitfight")
            #expect(words.contains("score-fight.ts") && words.contains("AGENTS.md") && find(drawer, FilesID.filter) != nil)
        case .changes:
            #expect(text(shell, ShellID.drawerMeta) == "3 files")
            #expect(words.contains("route.ts") && words.contains("tiedWith: number;"))
        case .checks:
            #expect(text(shell, ShellID.drawerMeta) == "3 of 4 passed")
            #expect(words.contains("Typecheck") && words.contains("iOS simulator build") && words.contains("running"))
        case .terminal, .tools: break
        }
        // The header of design 15: the counts of the diff left of the host chip.
        let header = try #require(find(shell, ShellID.header))
        let counts = topFrame(try #require(find(shell, ReviewID.part("counts"))), in: shell)
        let chip = topFrame(try #require(find(header, ShellID.hostChip)), in: shell)
        #expect(text(shell, ChangesID.added) == "+32" && text(shell, ChangesID.removed) == "-4")
        #expect(counts.maxX <= chip.minX - Theme.Review.headerGap + 1 && counts.maxX >= chip.minX - 2 * Theme.Review.headerGap)
        #expect(text(shell, PullRequestBarID.chip) == "#412")
        let tabs = topFrame(try #require(find(shell, ChatShellID.header)), in: shell)
        #expect(tabs.maxX < topFrame(try #require(find(shell, ShellID.headerRight)), in: shell).minX, "the parts do not cover the chat tabs")
        // The count of the changed files on the icon of the Changes drawer.
        #expect(shell.changesCount == 3 && find(shell, ShellID.changesBadge)?.isHidden == false)
        #expect(strays(drawer).isEmpty, "\(strays(drawer))")
        #expect(inkShare(of: png, background: Theme.Color.bg) > 0.02)
    }
    // The window with no drawer keeps its header parts and shows the count of the rail.
    let window = try Fixture.chatWindow()
    _ = host(window.shell, size: Theme.Metric.referenceSize)
    try shoot(window.shell, size: Theme.Metric.referenceSize, as: "a35-chat.png")
    #expect(window.shell.unreadCount == 4, "needs you 1, unread 2, error 1")
    #expect(text(window.shell, UnreadID.badgeText) == "4")
}

@MainActor @Test func a35_aDrawerKeepsItsBodyWhenTheModelOfTheShellChanges() throws {
    let window = try Fixture.chatWindow(drawer: .files)
    let shell = window.shell
    let nsWindow = host(shell, size: Theme.Metric.referenceSize)
    let panel = try #require(find(shell, ShellID.drawer))
    let filter = try #require(find(shell, FilesID.filter))
    #expect(nsWindow.makeFirstResponder(filter))
    // A dot of the rail changes: the shell builds its views again.
    var model = shell.model
    model.rail[0].items[1].pulses.toggle()
    shell.model = model
    shell.layoutSubtreeIfNeeded()
    #expect(find(shell, ShellID.drawer) === panel && find(shell, FilesID.filter) === filter, "the same views")
    #expect(filter.window === nsWindow && (nsWindow.firstResponder as? NSView)?.isDescendant(of: filter) == true, "the filter keeps the keyboard")
    // Another drawer is another panel, and the Terminal drawer has no body of the review.
    #expect(press(shell, ShellID.tool(.terminal)))
    shell.layoutSubtreeIfNeeded()
    let terminal = try #require(find(shell, ShellID.drawer))
    #expect(terminal !== panel && find(terminal, FilesID.filter) == nil && find(terminal, ShellID.tabBar) != nil)
}

@MainActor @Test func a35_aDrawerWithNothingToShowSaysWhatToDo() throws {
    // No workspace: the drawer says so and opens the list.
    let window = try Fixture.chatWindow(drawer: .files)
    let shell = window.shell
    _ = host(shell, size: Theme.Metric.referenceSize)
    window.work.railClick(Fixture.chatWorkspaceID)
    shell.layoutSubtreeIfNeeded()
    #expect(text(shell, ReviewID.hintText) == "No workspace is open.")
    #expect(find(shell, ShellID.headerRight) == nil)
    #expect(press(shell, ReviewID.hintButton) && window.work.isListOpen)
    try shoot(shell, size: Theme.Metric.referenceSize, as: "a35-drawer-no-workspace.png")

    // A plain folder has no git: Changes says so and offers the files.
    let plain = try Fixture.window(drawer: .changes)
    _ = host(plain.shell, size: Theme.Metric.referenceSize)
    plain.work.railClick(Fixture.workspaceID)
    plain.work.railClick("w-notes")
    plain.shell.layoutSubtreeIfNeeded()
    #expect(text(plain.shell, ReviewID.hintText)?.contains("plain folder") == true)
    #expect(press(plain.shell, ReviewID.hintButton))
    #expect(plain.shell.model.drawer == .files)

    // A workspace that is being made.
    plain.work.railClick("w-lisbon")
    plain.shell.layoutSubtreeIfNeeded()
    #expect(text(plain.shell, ReviewID.hintText)?.contains("is being set up") == true)
    #expect(find(plain.shell, ReviewID.hintButton)?.isHidden == true)

    // One whose setup failed: "Try again", as its bar has it.
    plain.work.railClick("w-osaka")
    plain.shell.layoutSubtreeIfNeeded()
    #expect(text(plain.shell, ReviewID.hintText)?.contains("The setup of this workspace failed") == true)
    #expect(text(plain.shell, ReviewID.hintButton) == "Try again" && isOn(plain.shell, ReviewID.hintButton))
}

// MARK: - Files, the peek and the editor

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
        let shell = bench.shell
        #expect(await bench.commands { if case .listFiles(let list) = $0 { list } else { nil } }.isEmpty, "no list before the drawer opens")
        #expect(press(shell, ShellID.tool(.files)))
        try await a35Until("the list of both pages") { bench.review.listing?.items.count == 3 }
        let lists = await bench.commands { if case .listFiles(let list) = $0 { list } else { nil } }
        #expect(lists.map(\.after) == ["", "web/a.ts"] && lists.allSatisfy { $0.workspaceID == a35Workspace })
        bench.layout()
        #expect(find(shell, FilesID.row("AGENTS.md")) != nil && find(shell, FilesID.row("web")) != nil)

        // A click on the folder opens it; a click on a file opens the peek.
        let view = try #require(find(shell, FilesID.table)?.enclosingScrollView?.superview as? FilesDrawerView)
        view.activate(row: try #require(view.model.rows.firstIndex { $0.id == "web" }))
        #expect(view.model.rows.map(\.id) == ["web", "web/a.ts", "web/b.ts", "AGENTS.md"])
        view.activate(row: try #require(view.model.rows.firstIndex { $0.id == "web/a.ts" }))
        try await a35Until("the peek shows the file") { (find(shell, PeekID.code) as? CodeView)?.text == content.value }
        let reads = await bench.commands { if case .readFile(let read) = $0 { read } else { nil } }
        #expect(reads.count == 1 && reads[0].path == "web/a.ts" && reads[0].workspaceID == a35Workspace && reads[0].offset == 0)
        #expect(reads[0].maxBytes == UInt32(Limits.fileReadMaxBytes))
        #expect(text(shell, PeekID.path) == "web/a.ts" && text(shell, PeekID.host) == "Home Mac")
        #expect(view.model.selectedPath == "web/a.ts", "the tree marks the open file")
        // The peek is over the middle pane and the drawer.
        let peek = try #require(find(shell, ShellID.peek))
        let drawer = try #require(find(shell, ShellID.drawer))
        #expect(shell.subviews.firstIndex(of: peek) ?? 0 > shell.subviews.firstIndex(of: drawer) ?? 0)
        #expect(topFrame(peek, in: shell) == topFrame(try #require(find(shell, ShellID.middle)), in: shell))
        bench.layout()
        try shoot(shell, size: Theme.Metric.referenceSize, as: "a35-peek.png")

        // The file changed on disk: the poll of the revision reads it again.
        content.value = "export const a = 2;\n"
        revision.value = "r2"
        bench.review.pollOpenFile()
        try await a35Until("the peek shows the new text") { (find(shell, PeekID.code) as? CodeView)?.text == content.value }
        let polls = await bench.commands { if case .readFile(let read) = $0, read.maxBytes == 0 { read } else { nil } }
        #expect(polls.count == 1 && polls[0].path == "web/a.ts", "the poll asks for the revision only")

        // A second file, the back button, and Escape.
        bench.review.send(FilesDrawerAction.open("AGENTS.md"))
        try await a35Until("the second file") { text(shell, PeekID.path) == "AGENTS.md" }
        #expect(find(shell, PeekID.tab("web/a.ts")) != nil && find(shell, PeekID.tab("AGENTS.md")) != nil)
        #expect(press(shell, PeekID.back))
        #expect(text(shell, PeekID.path) == "web/a.ts")
        #expect(bench.review.handleKey(try bench.key(escapeKey, "\u{1B}")))
        #expect(find(shell, ShellID.peek) == nil && !bench.review.hasPeek)
        #expect(!bench.review.handleKey(try bench.key(escapeKey, "\u{1B}")), "with no peek the key goes on")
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
        let shell = bench.shell
        bench.review.openPeek("notes.txt", line: nil)
        try await a35Until("the peek has the file") { (find(shell, PeekID.code) as? CodeView)?.text == "one\ntwo\n" }
        // "Open full": the editor is in the place of the chat, and the peek is gone.
        #expect(press(shell, PeekID.openFull))
        bench.layout()
        let editor = try #require(find(shell, ShellID.cover) as? EditorView)
        #expect(find(shell, ShellID.peek) == nil)
        #expect(topFrame(editor, in: shell) == topFrame(try #require(find(shell, ChatShellID.pane)), in: shell))
        #expect(editor.text == "one\ntwo\n" && text(shell, EditorID.path)?.contains("notes.txt") == true)
        let reads = await bench.commands { if case .readFile(let read) = $0 { read } else { nil } }
        #expect(reads.count == 1, "the editor takes what the peek read")
        try shoot(shell, size: Theme.Metric.referenceSize, as: "a35-editor.png")

        // A save writes the bytes with the line ends of the file and the revision that was read.
        try a35Type(editor, "one\ntwo\nthree\n")
        #expect(bench.review.editorIsDirty)
        #expect(press(shell, EditorID.save))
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
        #expect(press(shell, EditorID.save))
        try await a35Until("the conflict shows") { editor.model.conflict != nil }
        #expect(editor.model.conflict == EditorModel.Conflict(theirs: "theirs\n", revision: "r-agent"))
        writes = await bench.commands { if case .writeFile(let write) = $0 { write } else { nil } }
        #expect(writes.count == 2 && writes[1].baseRevision == saved && disk.value.text == "theirs\r\n", "nothing was written")
        bench.layout()
        try shoot(shell, size: Theme.Metric.referenceSize, as: "a35-editor-conflict.png")

        // "Keep mine" writes again with the revision of theirs.
        #expect(press(shell, EditorID.keepMine))
        try await a35Until("mine is written") { disk.value.text == "mine\r\n" }
        try await a35Until("the conflict is gone") { editor.model.conflict == nil && !editor.model.isSaving }
        writes = await bench.commands { if case .writeFile(let write) = $0 { write } else { nil } }
        #expect(writes.count == 3 && writes[2].baseRevision == "r-agent" && !bench.review.editorIsDirty)

        // "Take theirs" reads the file again.
        disk.value = ("again\r\n", "r-again")
        refuse.value = true
        try a35Type(editor, "x\n")
        #expect(press(shell, EditorID.save))
        try await a35Until("a second conflict") { editor.model.conflict != nil }
        #expect(press(shell, EditorID.takeTheirs))
        try await a35Until("theirs is the document") { editor.model.document?.text == "again\n" && editor.model.conflict == nil }
        #expect(editor.text == "again\n")

        // A host that fails says why, and the text stays.
        await bench.host.set(answer: { command in
            if case .writeFile = command.body { return a35Error(.failedPrecondition, "the workspace is not ready") }
            return nil
        })
        try a35Type(editor, "kept\n")
        #expect(press(shell, EditorID.save))
        try await a35Until("the error shows") { editor.model.error == "Not saved: the workspace is not ready" }
        #expect(editor.text == "kept\n" && bench.review.editorIsDirty)

        // The close button asks before the text is dropped, and gives the chat back.
        var asked: [String] = []
        bench.review.confirmDiscard = { path in
            asked.append(path)
            return asked.count > 1
        }
        #expect(press(shell, EditorID.close))
        #expect(find(shell, ShellID.cover) != nil, "\"Keep editing\": the editor stays")
        #expect(press(shell, EditorID.close))
        #expect(find(shell, ShellID.cover) == nil && asked == ["notes.txt", "notes.txt"])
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
        let shell = bench.shell
        // The counts are read when the workspace shows, with no drawer open.
        try await a35Until("the counts of the header") { text(shell, ChangesID.added) == "+1.2k" }
        #expect(text(shell, ChangesID.removed) == "-2" && shell.changesCount == 2)
        let asked = await bench.commands { if case .diffWorkspace(let diff) = $0 { diff } else { nil } }
        #expect(asked.count == 1 && asked[0].workspaceID == a35Workspace)
        #expect(await bench.commands { if case .diffFile(let file) = $0 { file } else { nil } }.isEmpty, "no diff of a file before the drawer opens")

        // The drawer: the list, and the diff of the first file with its old path.
        #expect(press(shell, ShellID.tool(.changes)))
        try await a35Until("the diff of the first file") { shownText(find(shell, ShellID.drawer)).contains("added web/new.ts") }
        var fileDiffs = await bench.commands { if case .diffFile(let file) = $0 { file } else { nil } }
        #expect(fileDiffs.last?.path == "web/new.ts" && fileDiffs.last?.oldPath == "web/old.ts" && fileDiffs.last?.workspaceID == a35Workspace)
        #expect(text(shell, ShellID.drawerMeta) == "2 files")

        // A click on the other file asks for its diff.
        #expect(press(shell, ChangesID.file("web/z.ts")))
        try await a35Until("the diff of the second file") { shownText(find(shell, ShellID.drawer)).contains("added web/z.ts") }
        fileDiffs = await bench.commands { if case .diffFile(let file) = $0 { file } else { nil } }
        #expect(fileDiffs.last?.path == "web/z.ts" && fileDiffs.last?.oldPath == "")

        // A click on a line of the diff opens the file in the peek at that line.
        let view = try #require(find(shell, ChangesID.diff)?.enclosingScrollView?.superview as? ChangesDrawerView)
        view.activateDiffRow(2)
        try await a35Until("the peek at line 4") { (find(shell, PeekID.code) as? CodeView)?.cursorLine == 4 }
        #expect(text(shell, PeekID.path) == "web/z.ts")
        let reads = await bench.commands { if case .readFile(let read) = $0 { read } else { nil } }
        #expect(reads.last?.path == "web/z.ts")
        bench.review.send(PeekAction.close)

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
        try await a35Until("the diff is read again") { text(shell, ChangesID.added) == "+7" }
        #expect(shell.changesCount == 1 && text(shell, ShellID.drawerMeta) == "1 file")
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
        let shell = bench.shell
        // The workspace on the screen is watched on its `git:` stream.
        try await a35Until("the stream is subscribed") { await bench.host.subscribed.contains("git:\(a35Workspace)") }
        try await a35Until("Push shows") { isShown(shell, PullRequestBarID.push) }
        #expect(isShown(shell, PullRequestBarID.create), "a GitHub origin and a login: Open PR")
        #expect(find(shell, PullRequestBarID.chip)?.isHidden != false)

        // "Push": no force. Origin moved: the confirmation of a push with force.
        #expect(press(shell, PullRequestBarID.push))
        try await a35Until("the confirmation shows") { find(shell, ForcePushID.push) != nil }
        var pushes = await bench.commands { if case .pushBranch(let push) = $0 { push } else { nil } }
        #expect(pushes.count == 1 && !pushes[0].force && pushes[0].workspaceID == a35Workspace)
        #expect(text(shell, ForcePushID.branch)?.contains("bern/standings-tie-break") == true && bench.review.hasSheet)
        bench.layout()
        try shoot(shell, size: Theme.Metric.referenceSize, as: "a35-force-push.png")

        // "Push with force": `force` true. It works: the sheet closes and the button goes.
        pushAnswer.value = .pullRequest(pullRequest(7))
        #expect(press(shell, ForcePushID.push))
        try await a35Until("the push with force is done") { !bench.review.hasSheet }
        pushes = await bench.commands { if case .pushBranch(let push) = $0 { push } else { nil } }
        #expect(pushes.count == 2 && pushes[1].force)
        #expect(find(shell, WorkShellID.sheet) == nil)
        #expect(text(shell, PullRequestBarID.chip) == "#7" && !isShown(shell, PullRequestBarID.push), "the answer of the push shows at once")

        // Any other refusal is no offer of force: it is said, with its text.
        await bench.host.sendGit(gitState(unpushed: 1), of: a35Workspace)
        try await a35Until("Push shows again") { isShown(shell, PullRequestBarID.push) }
        pushAnswer.value = a35Error(.failedPrecondition, "this project has no GitHub origin")
        #expect(press(shell, PullRequestBarID.push))
        try await a35Until("the refusal shows") { bench.chat.lastError == "The push failed: this project has no GitHub origin" }
        #expect(!bench.review.hasSheet && find(shell, ForcePushID.push) == nil)
        #expect(isShown(shell, PullRequestBarID.error))

        // The stream: a pull request, behind, and an error of the ask.
        await bench.host.sendGit(
            gitState(behind: 3, pullRequest: pullRequest(412, .draft, checks: [("ci / test", .failed, "https://ci.example/1"), ("lint", .passed, "http://plain.example/2")])),
            of: a35Workspace)
        try await a35Until("the chip of the pull request") { text(shell, PullRequestBarID.chip) == "#412" }
        #expect(close((find(shell, PullRequestBarID.chip) as? NSButton)?.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, Theme.Color.soft), "a draft is soft")
        #expect(text(shell, BehindID.text) == "Behind origin/main by 3" && isShown(shell, BehindID.rebase))
        #expect(!isShown(shell, PullRequestBarID.push) && !isShown(shell, PullRequestBarID.create))
        bench.layout()
        #expect(cutLabels(try #require(find(shell, ShellID.header))).isEmpty)

        // A click on the chip opens its address.
        #expect(press(shell, PullRequestBarID.chip))
        #expect(bench.opened == [URL(string: "https://github.com/fitfight/fitfight/pull/412")])

        // The Checks drawer: the checks of the stream; only an https address opens.
        #expect(press(shell, ShellID.tool(.checks)))
        bench.layout()
        #expect(text(shell, ShellID.drawerMeta) == "1 of 2 passed")
        #expect(text(shell, ChecksID.word("ci / test")) == "failed" && text(shell, ChecksID.word("lint")) == "passed")
        #expect(press(shell, ChecksID.row("ci / test")))
        #expect(bench.opened.last == URL(string: "https://ci.example/1"))
        let count = bench.opened.count
        bench.review.send(ChecksDrawerAction.openURL("http://plain.example/2"))
        bench.review.send(ChecksDrawerAction.openURL("file:///etc/passwd"))
        #expect(bench.opened.count == count, "no other scheme opens")

        // The stream ends for another workspace when the selection changes.
        bench.window.work.railClick("ws-strava")
        try await a35Until("the old stream is let go") { await bench.host.unsubscribed.contains("git:\(a35Workspace)") }
        try await a35Until("the new stream is watched") { await bench.host.subscribed.contains("git:ws-strava") }
        #expect(find(shell, PullRequestBarID.chip)?.isHidden != false, "the state of the workspace before does not show")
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
        let shell = bench.shell
        // The Checks drawer of a branch with no pull request offers to make one.
        try await a35Until("the drawer offers a pull request") { text(shell, ReviewID.hintText) == "This branch has no pull request." }
        #expect(press(shell, ReviewID.hintButton))
        try await a35Until("the sheet counts the files that are not committed") { bench.review.pullRequestSheet?.uncommitted == 2 }
        bench.layout()
        // The title of the newest chat, and the titles of the chats in the body.
        #expect((find(shell, PullRequestSheetID.title) as? NSTextField)?.stringValue == "Tie badge copy")
        let body = try #require(find(shell, PullRequestSheetID.body) as? NSTextView)
        #expect(body.string == "Made with Bastion.\n\n- `Tie badge copy`\n- `Review before merge`\n- `Tie-break rule`")
        #expect(text(shell, PullRequestSheetID.branches) == "bern/standings-tie-break into main")
        #expect(text(shell, PullRequestSheetID.uncommitted) == PullRequestDraft.uncommittedText(2))
        try shoot(shell, size: Theme.Metric.referenceSize, as: "a35-pr-sheet.png")

        // The owner edits, and "Create" sends his text.
        let title = try #require(find(shell, PullRequestSheetID.title) as? NSTextField)
        title.stringValue = "  Ties share a rank "
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: title)
        #expect(press(shell, PullRequestSheetID.draft))
        #expect(press(shell, PullRequestSheetID.create))
        try await a35Until("the refusal shows in the sheet") { text(shell, PullRequestSheetID.problem) == "the branch has no commit to propose" }
        var creates = await bench.commands { if case .createPullRequest(let create) = $0 { create } else { nil } }
        #expect(creates.count == 1 && creates[0].title == "Ties share a rank" && creates[0].draft && creates[0].workspaceID == a35Workspace)
        #expect(creates[0].body == body.string)
        #expect((find(shell, PullRequestSheetID.title) as? NSTextField)?.stringValue == "  Ties share a rank ", "what the owner wrote stays")

        // It works: the sheet closes and the chip shows before the stream says so.
        answer.value = .pullRequest(pullRequest(9, .draft))
        #expect(press(shell, PullRequestSheetID.create))
        try await a35Until("the sheet closes") { !bench.review.hasSheet }
        creates = await bench.commands { if case .createPullRequest(let create) = $0 { create } else { nil } }
        #expect(creates.count == 2 && find(shell, WorkShellID.sheet) == nil)
        #expect(text(shell, PullRequestBarID.chip) == "#9")
        #expect(text(shell, ChecksID.empty) == "This pull request has no check.")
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
        let shell = bench.shell
        try await a35Until("Behind shows") { text(shell, BehindID.text) == "Behind origin/main by 2" }
        #expect(press(shell, BehindID.rebase))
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
        let shell = bench.shell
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
        let composer = try #require(find(shell, ChatShellID.pane)).subviews.compactMap { $0 as? ComposerView }.first
        // The list of the fixture has the chat on the default account "a".
        #expect(composer?.model.accounts == ["a", "Claude Max 1", "Claude Max 2"] && composer?.model.account == "a")
        #expect(isShown(shell, ComposerID.account))

        // A choice of the picker: the confirmation, with the costs. Nothing is sent yet.
        bench.chat.send(ComposerAction.pickAccount("Claude Max 2"))
        bench.layout()
        #expect(bench.chat.hasSheet && text(shell, AccountChangeID.text)?.contains("Claude Max 2") == true)
        #expect(text(shell, AccountChangeID.cost(0))?.hasSuffix(ChatAccounts.costs[0]) == true)
        #expect(await bench.commands { if case .updateChat(let update) = $0 { update } else { nil } }.isEmpty)
        try shoot(shell, size: Theme.Metric.referenceSize, as: "a35-account-change.png")

        // "Continue": `update_chat` with the account. The host refuses: the sheet says why.
        #expect(press(shell, AccountChangeID.confirm))
        try await a35Until("the refusal shows") { text(shell, AccountChangeID.problem)?.contains("is not logged in on this host") == true }
        var updates = await bench.commands { if case .updateChat(let update) = $0 { update } else { nil } }
        #expect(updates.count == 1 && updates[0].chatID == record.chatID && updates[0].account == "Claude Max 2" && updates[0].hasAccount)
        #expect(!updates[0].hasTitle && !updates[0].hasModel && !updates[0].hasEffort)
        refuse.value = false
        #expect(press(shell, AccountChangeID.confirm))
        try await a35Until("the sheet closes") { !bench.chat.hasSheet }
        #expect(find(shell, WorkShellID.sheet) == nil)
        // Cancel sends nothing.
        bench.chat.send(ComposerAction.pickAccount("Claude Max 2"))
        #expect(press(shell, AccountChangeID.cancel) && !bench.chat.hasSheet)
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
        try await a35Until("the limit line shows") { find(shell, LimitWaitID.text) != nil }
        bench.layout()
        #expect(text(shell, LimitWaitID.text) == "Account a is at its limit. The time of its reset is not known.")
        #expect(isOn(shell, LimitWaitID.continueOn("Claude Max 1")))
        #expect(isOn(shell, LimitWaitID.continueOn("Claude Max 2")) && isOn(shell, LimitWaitID.wait))
        let line = topFrame(try #require(find(shell, LimitWaitID.text)?.superview), in: shell)
        let box = topFrame(try #require(find(shell, ComposerID.box)), in: shell)
        #expect(line.maxY <= box.minY && line.width == box.width, "above the composer, as wide as its box")
        try shoot(shell, size: Theme.Metric.referenceSize, as: "a35-limit-wait.png")

        // "Continue on account": the change, then the turn again, in this order.
        #expect(press(shell, LimitWaitID.continueOn("Claude Max 2")))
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
        try await a35Until("the buttons are on again") { isOn(shell, LimitWaitID.wait) }
        #expect(press(shell, LimitWaitID.wait))
        bench.layout()
        #expect(find(shell, LimitWaitID.text) == nil)
        #expect(await bench.commands { if case .retryChat(let retry) = $0 { retry } else { nil } }.count == 1)
    }
}

@MainActor @Test func a35_theOrganizationSettingSendsAccountChange() async throws {
    try await withA35 { bench in
        let shell = bench.shell
        bench.window.work.connection = { _ in bench.connection }
        bench.window.open(.organization)
        bench.layout()
        // "Change account at a limit" is in the sheet, on "Automatic".
        let menu = try #require(find(shell, AccountChangeSettingID.menu) as? NSPopUpButton)
        #expect(menu.titleOfSelectedItem == "Automatic" && isShown(shell, AccountChangeSettingID.label))
        try shoot(shell, size: Theme.Metric.referenceSize, as: "a35-organization.png")
        #expect(strays(try #require(find(shell, WorkShellID.sheet))).isEmpty)
        #expect(pickItem(menu.menu, "manual"))
        bench.layout()
        guard case .organizationSettings(let form, _) = bench.window.work.sheet else {
            Issue.record("the sheet is gone")
            return
        }
        #expect(form.organization.accountChange == "manual")
        #expect((find(shell, AccountChangeSettingID.menu) as? NSPopUpButton)?.titleOfSelectedItem == "Manual")
        #expect(press(shell, OrganizationSettingsID.save))
        try await a35Until("the organization was sent") { await bench.commands { if case .updateOrganization(let update) = $0 { update } else { nil } }.count == 1 }
        let sent = await bench.commands { if case .updateOrganization(let update) = $0 { update } else { nil } }
        #expect(sent[0].organization.accountChange == "manual" && sent[0].organization.organizationID == "o2")
    }
}

// MARK: - Ports

@MainActor @Test func a35_thePortsOfTheHostStreamAreLinksAndAClickForwardsThenOpensTheBrowser() async throws {
    try await withA35 { bench in
        let shell = bench.shell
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
        #expect(shownText(find(shell, PortLinksID.link(3000))) == "localhost:3000" && shownText(find(shell, PortLinksID.link(5173))) == "localhost:5173")

        // A port of this Mac needs no forward: the browser opens at once.
        #expect(press(shell, PortLinksID.link(3000)))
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
        #expect(shownText(find(shell, PortLinksID.link(5173))) == "localhost:\(local)", "the link shows the port of the forward")
        try shoot(shell, size: Theme.Metric.referenceSize, as: "a35-ports.png")

        // A second click opens the browser again, with no second forward.
        await bench.review.openPort(5173)
        #expect(await bench.review.forwarder.forwards.count == 1 && bench.opened.count == 3)

        // "Stop forwarding" closes it.
        bench.review.send(PortLinksAction.close(port: 5173))
        try await a35Until("the forward is closed") { await bench.review.forwarder.forwards.isEmpty }
        bench.layout()
        #expect(shownText(find(shell, PortLinksID.link(5173))) == "localhost:5173")

        // The port stops listening: its link goes.
        listening.ports.removeLast()
        message.hostEvent.event = .workspacePorts(listening)
        PortsStore.reduce(&ports, message)
        bench.review.render()
        bench.layout()
        #expect(find(shell, PortLinksID.link(5173)) == nil && find(shell, PortLinksID.link(3000)) != nil)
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

        // The menu item "Usage": the sheet of card A32b opens and fills from the host.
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
        let usage = UsageController(shell: bench.shell)
        usage.now = { now }
        usage.timeZone = zone
        usage.host = { ("home", bench.connection) }
        usage.changed = { usage.render() }
        usage.open()
        #expect(usage.hasSheet && usage.model?.isLoading == true)
        try await a35Until("the sheet has the rows of the host") { usage.model?.rows.count == 3 && usage.model?.isLoading == false }
        bench.layout()
        #expect(find(bench.shell, UsageSheetID.heading) != nil && find(bench.shell, UsageSheetID.chart) != nil)
        try shoot(bench.shell, size: Theme.Metric.referenceSize, as: "a35-usage.png")
        // A tab asks again, for the keys of that view.
        let before = await queries().count
        #expect(press(bench.shell, UsageSheetID.tab(.tools)))
        try await a35Until("the tools are asked") { await queries().count == before + 1 }
        #expect(await queries().last?.groupBy == [.tool, .source] && usage.model?.view == .tools)
        // The close button takes the sheet away.
        #expect(press(bench.shell, UsageSheetID.close))
        #expect(!usage.hasSheet && find(bench.shell, WorkShellID.sheet) == nil)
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
        let shell = bench.shell
        // A read that fails: the peek says so, with "Try again".
        fails.value = true
        bench.review.openPeek("notes.txt", line: nil)
        try await a35Until("the peek says that the read failed") { text(shell, PeekID.status) == "Not read: the disk did not answer" }
        bench.layout()
        #expect(isOn(shell, PeekID.retry))
        fails.value = false
        #expect(press(shell, PeekID.retry))
        try await a35Until("the peek shows the file") { (find(shell, PeekID.code) as? CodeView)?.text == "one\n" }
        #expect(find(shell, PeekID.retry)?.isHidden == true)
        bench.review.send(PeekAction.close)

        // The same in the editor, which has no document yet.
        fails.value = true
        bench.review.openEditor("notes.txt")
        let editor = try #require(find(shell, ShellID.cover) as? EditorView)
        try await a35Until("the editor says that the read failed") { editor.model.error == "The file was not read: the disk did not answer" }
        bench.layout()
        #expect(isOn(shell, EditorID.reload) && text(shell, EditorID.reload) == "Try again")
        fails.value = false
        #expect(press(shell, EditorID.reload))
        try await a35Until("the editor has the file") { editor.text == "one\n" && editor.model.error.isEmpty }

        // An agent deletes the file while the owner edits it: a notice with two ways on.
        try a35Type(editor, "one\nmine\n")
        exists.value = false
        bench.review.pollOpenFile()
        try await a35Until("the editor says that the file is gone") { editor.model.deleted }
        bench.layout()
        #expect(text(shell, EditorID.notice) == "This file was deleted on disk." && editor.text == "one\nmine\n")
        #expect(isOn(shell, EditorID.saveAsNew) && isOn(shell, EditorID.noticeClose))
        try shoot(shell, size: Theme.Metric.referenceSize, as: "a35-editor-deleted.png")
        // No poll asks again while it is gone.
        let reads = await bench.commands { if case .readFile(let read) = $0 { read } else { nil } }.count
        bench.review.pollOpenFile()
        try await Task.sleep(for: .milliseconds(100))
        #expect(await bench.commands { if case .readFile(let read) = $0 { read } else { nil } }.count == reads)

        // "Save as new file" sends `create` with no revision.
        #expect(press(shell, EditorID.saveAsNew))
        try await a35Until("the new file is written") { editor.model.document?.revision == "r-new" && !editor.model.deleted }
        let writes = await bench.commands { if case .writeFile(let write) = $0 { write } else { nil } }
        #expect(writes.count == 1 && writes[0].create && writes[0].baseRevision.isEmpty && String(decoding: writes[0].data, as: UTF8.self) == "one\nmine\n")
        #expect(!bench.review.editorIsDirty && find(shell, EditorID.saveAsNew)?.isHiddenOrHasHiddenAncestor == true)
    }
}

@MainActor @Test func a35_noForwardForAHostWithNoTokenOrForAPortThatIsNotListed() async throws {
    try await withA35 { bench in
        let shell = bench.shell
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
        #expect(find(shell, PortLinksID.link(5173))?.toolTip?.contains("Pair it again") == true)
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
        let shell = bench.shell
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
        #expect(isOn(shell, LimitWaitID.continueOn("Claude Max 1")))

        // The answer of the host waits. The owner looks at another chat and comes back.
        await bench.host.hold { if case .updateChat = $0.body { true } else { false } }
        #expect(press(shell, LimitWaitID.continueOn("Claude Max 1")))
        try await a35Until("the change is at the host") { await bench.commands { if case .updateChat(let update) = $0 { update } else { nil } }.count == 1 }
        #expect(press(shell, ChatTabsID.tab(Fixture.chatIDs[1])))
        #expect(press(shell, ChatTabsID.tab(chatID)))
        bench.layout()
        #expect(!isOn(shell, LimitWaitID.continueOn("Claude Max 1")), "the choice is still on its way: its buttons are off")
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
        let shell = bench.shell
        let archive = bench.window.archive
        #expect(archive.blocked == nil && AppModel.archiveIsBuilt)
        // The menu item: the sheet opens at once, and fills from `preview_archive`.
        archive.open()
        #expect(archive.hasSheet && bench.window.work.chatSheetIsOpen())
        bench.layout()
        #expect(text(shell, ArchiveSheetID.heading) == "Archive Standings tie-break?" && isShown(shell, ArchiveSheetID.loading))
        try await a35Until("the preview fills the sheet") { archive.sheet?.plan?.entries.count == 3 }
        bench.layout()
        let previews = await bench.commands { if case .previewArchive(let preview) = $0 { preview } else { nil } }
        #expect(previews.count == 1 && previews[0].workspaceID == a35Workspace)
        #expect(text(shell, ArchiveSheetID.detail("export.csv"))?.hasPrefix("Git would change its bytes") == true)
        #expect(text(shell, ArchiveSheetID.stops) == "This stops 1 chat that runs (Review before merge).")
        try shoot(shell, size: Theme.Metric.referenceSize, as: "a35-archive-sheet.png")

        // A choice of a row, then "Archive": one choice for each entry.
        #expect(pickItem(menuOf(shell, ArchiveSheetID.choice("logs/")), LostChoice.delete.rawValue))
        bench.layout()
        #expect(archive.sheet?.plan?.choice(for: "logs/") == .delete)
        // A file came after the preview: nothing was moved, the list is asked again, and the choice stays.
        entries.change { $0.append(lost("new.bin", .tooLarge)) }
        #expect(press(shell, ArchiveSheetID.archive))
        try await a35Until("the list of now") { archive.sheet?.plan?.entries.count == 4 && archive.sheet?.isArchiving == false }
        bench.layout()
        var sent = await bench.host.commands.filter { if case .archiveWorkspace = $0.body { true } else { false } }
        #expect(sent.count == 1 && sent[0].archiveWorkspace.workspaceID == a35Workspace)
        #expect(sent[0].archiveWorkspace.choices.map(\.path) == ["big.bin", "export.csv", "logs/"])
        #expect(sent[0].archiveWorkspace.choices.map(\.choice) == [.keep, .keep, .delete])
        #expect(text(shell, ArchiveSheetID.problem)?.hasPrefix("Files changed since this list was made.") == true)
        #expect(archive.sheet?.plan?.choice(for: "logs/") == .delete && archive.sheet?.plan?.choice(for: "new.bin") == .keep)
        #expect(await bench.commands { if case .previewArchive(let preview) = $0 { preview } else { nil } }.count == 2)

        // A step fails: the sheet stays with the reason, and "Archive" sends a new command.
        answer.value = a35Error(.toolFailed, "the checkpoint failed: nothing was archived")
        #expect(press(shell, ArchiveSheetID.archive))
        try await a35Until("the failure shows") { archive.sheet?.error.hasPrefix("the checkpoint failed: nothing was archived") == true }
        bench.layout()
        #expect(isOn(shell, ArchiveSheetID.archive) && isOn(shell, ArchiveSheetID.cancel), "a next step: try again, or cancel")
        var done = PWWorkspace()
        done.workspaceID = a35Workspace
        done.state = .archived
        answer.value = .workspace(done)
        #expect(press(shell, ArchiveSheetID.archive))
        try await a35Until("the sheet closes") { !archive.hasSheet }
        sent = await bench.host.commands.filter { if case .archiveWorkspace = $0.body { true } else { false } }
        #expect(sent.count == 3 && Set(sent.map(\.commandID)).count == 3, "each send has its own command_id (decision 33)")
        #expect(sent[2].archiveWorkspace.choices.count == 4)
        #expect(find(shell, WorkShellID.sheet) == nil)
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
        let shell = bench.shell
        let archive = bench.window.archive
        // The archived workspaces are not in the rail and not in the list: they are a group under it.
        #expect(!shell.model.rail.flatMap(\.items).contains { $0.id == "ws-onboarding" })
        bench.window.work.toggleList()
        bench.layout()
        #expect(find(shell, WorkID.row("ws-onboarding")) == nil)
        #expect(text(shell, ArchivedListID.count) == "2" && text(shell, ArchivedListID.name("ws-onboarding")) == "Onboarding copy")
        #expect(text(shell, ArchivedListID.meta("ws-onboarding")) == "9 Nov" && text(shell, ArchivedListID.meta("ws-push-tokens")) == "3 Oct")
        let rows = findAll(shell, prefix: "archived.row.").map { topFrame($0, in: shell) }
        #expect(rows.count == 2 && rows[0].minY < rows[1].minY, "the newest archive first")
        let panel = topFrame(try #require(find(shell, WorkShellID.panel)), in: shell)
        #expect(rows.allSatisfy { panel.contains($0) } && abs(rows[1].maxY - panel.maxY) < 16, "at the bottom of the list")
        try shoot(shell, size: Theme.Metric.referenceSize, as: "a35-list-archived.png")

        // "Restore": the row says so while the host works; a refusal shows in the row, with its buttons.
        await bench.host.hold { if case .restoreWorkspace = $0.body { true } else { false } }
        #expect(press(shell, ArchivedListID.restore("ws-onboarding")))
        try await a35Until("the restore is at the host") { await bench.commands { if case .restoreWorkspace(let restore) = $0 { restore } else { nil } }.count == 1 }
        bench.layout()
        #expect(text(shell, ArchivedListID.meta("ws-onboarding")) == "Restoring…" && !isShown(shell, ArchivedListID.restore("ws-onboarding")))
        await bench.host.release()
        try await a35Until("the refusal shows in the row") { archive.rows(ofHost: Fixture.workHostID).first?.state == .failed("the branch has new commits since the archive: make a new workspace from it") }
        bench.layout()
        #expect(isOn(shell, ArchivedListID.restore("ws-onboarding")) && isOn(shell, ArchivedListID.delete("ws-onboarding")))
        #expect(find(shell, ArchivedListID.meta("ws-onboarding"))?.toolTip?.contains("make a new workspace from it") == true)

        // It works the second time, as a new command: the window shows the workspace.
        var back = PWWorkspace()
        back.workspaceID = "ws-onboarding"
        back.state = .ready
        restoreAnswer.value = .workspace(back)
        #expect(press(shell, ArchivedListID.restore("ws-onboarding")))
        try await a35Until("the second restore is done") { bench.window.work.selectedWorkspaceID == "ws-onboarding" }
        let restores = await bench.host.commands.filter { if case .restoreWorkspace = $0.body { true } else { false } }
        #expect(restores.count == 2 && restores[0].commandID != restores[1].commandID && restores[1].restoreWorkspace.workspaceID == "ws-onboarding")
        // What the `host` stream says after: it is ready, and in the list again.
        a35ChangeWork(bench) { work in
            for index in work.workspaces.indices where work.workspaces[index].workspaceID == "ws-onboarding" { work.workspaces[index].state = .ready }
        }
        #expect(bench.window.work.selected?.workspace.workspaceID == "ws-onboarding" && archive.rows(ofHost: Fixture.workHostID).map(\.id) == ["ws-push-tokens"])

        // "Delete" asks for the name first, and sends it.
        bench.window.work.toggleList()
        bench.layout()
        #expect(press(shell, ArchivedListID.delete("ws-push-tokens")))
        bench.layout()
        #expect(archive.hasSheet && text(shell, DeleteWorkspaceID.heading)?.contains("Push token cleanup") == true)
        #expect(!isOn(shell, DeleteWorkspaceID.delete), "nothing is deleted before the name is typed")
        #expect(await bench.commands { if case .deleteWorkspace(let delete) = $0 { delete } else { nil } }.isEmpty)
        let field = try #require(find(shell, DeleteWorkspaceID.name) as? NSTextField)
        field.stringValue = "Push token cleanup"
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
        try shoot(shell, size: Theme.Metric.referenceSize, as: "a35-delete-sheet.png")
        #expect(press(shell, DeleteWorkspaceID.delete))
        try await a35Until("the refusal shows in the sheet") { archive.deleteSheet?.error == "the name does not match" && archive.deleteSheet?.isDeleting == false }
        bench.layout()
        #expect(field.stringValue == "Push token cleanup" && isOn(shell, DeleteWorkspaceID.delete), "the name stays, and Delete tries again")
        deleteAnswer.value = .done(PWDone())
        #expect(press(shell, DeleteWorkspaceID.delete))
        try await a35Until("the sheet closes") { !archive.hasSheet }
        let deletes = await bench.host.commands.filter { if case .deleteWorkspace = $0.body { true } else { false } }
        #expect(deletes.count == 2 && deletes[0].commandID != deletes[1].commandID)
        #expect(deletes[1].deleteWorkspace.workspaceID == "ws-push-tokens" && deletes[1].deleteWorkspace.name == "Push token cleanup")

        // An archive that stopped at a step: the bar says so, with "Try again" and no "Discard".
        bench.window.work.toggleList()
        a35ChangeWork(bench) { work in
            for index in work.workspaces.indices where work.workspaces[index].workspaceID == "ws-onboarding" {
                work.workspaces[index].state = .archiving
                work.workspaces[index].error.message = "git worktree remove failed"
            }
        }
        #expect(text(shell, WorkspaceBarID.text) == "The archive stopped: git worktree remove failed")
        #expect(find(shell, WorkspaceBarID.discard) == nil && archive.blocked == nil)
        #expect(press(shell, WorkspaceBarID.retry))
        try await a35Until("the archive is sent again") { await bench.commands { if case .archiveWorkspace(let archive) = $0 { archive } else { nil } }.count == 1 }
        let again = await bench.commands { if case .archiveWorkspace(let archive) = $0 { archive } else { nil } }
        #expect(again[0].workspaceID == "ws-onboarding")
        #expect(await bench.commands { if case .retryWorkspace(let retry) = $0 { retry } else { nil } }.isEmpty, "not the retry of a setup")
        // While it runs with no error: "Archiving…", and the menu item is off.
        a35ChangeWork(bench) { work in
            for index in work.workspaces.indices where work.workspaces[index].workspaceID == "ws-onboarding" { work.workspaces[index].error.message = "" }
        }
        #expect(text(shell, WorkspaceBarID.text) == "Archiving…" && find(shell, WorkspaceBarID.retry) == nil)
        #expect(archive.blocked == "This workspace is being archived.")
    }
}

/// The app reads one text of `archive_workspace`: the engine has it once.
@Test func a35_theFilesChangedTextOfTheAppIsTheTextOfTheEngine() async throws {
    let source = try String(contentsOf: repoRoot.appendingPathComponent("engine/work/src/archive.rs"), encoding: .utf8)
    let text = await MainActor.run { ArchiveController.filesChanged }
    #expect(source.contains("\"\(text)\""))
}
