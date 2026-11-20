import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A945c: the review of a workspace that moves or moved sends
// nothing (CONTRACTS-8.md 7.12), and says why in the words of A945b's
// buttons. The header (Rebase, Push, Open PR, the port links) needs the
// `git:` stream, which the host refuses there: it goes, and each drawer says
// why. What outlives the move sends nothing, its button off with the reason:
// the sheets of a pull request, of a push with force and of an archive
// opened before it, the Tools drawer's switches, an editor's save, a port's
// forward. Called directly, each sends nothing; ready again, each sends as
// before. Design 15's window joined to a scripted host (`A35Support.swift`).

private let studio = "host-studio"

@MainActor
private func a945cNames(_ hostID: String) -> String? { hostID == studio ? "Studio" : nil }

/// The reason of each state, with the other host named.
private func a945cReason(_ state: PWWorkspaceState) -> String { state == .moving ? "Moving to Studio" : "Moved to Studio" }

/// The workspace of the bench in `state`, moving or moved to Studio, or as
/// in `ready` (`nil`), for every controller of the window, drawn again.
@MainActor
private func a945cPut(_ bench: A35Bench, _ ready: [WorkHost], _ state: PWWorkspaceState?) {
    let changed = ready.map { host in
        var host = host
        host.work.workspaces = host.work.workspaces.map { workspace in
            guard let state, workspace.workspaceID == a35Workspace else { return workspace }
            var moved = workspace
            moved.state = state
            moved.movedToHostID = studio
            return moved
        }
        return host
    }
    bench.window.work.hosts = { changed }
    bench.chat.hosts = { changed }
    bench.review.hosts = { changed }
    bench.window.refresh()
    bench.layout()
}

/// The commands that send for the workspace that the host got, by name, in order.
private func a945cSends(_ bench: A35Bench) async -> [String] {
    await bench.commands { body -> String? in
        switch body {
        case .pushBranch(let push): push.force ? "push_branch force" : "push_branch"
        case .createPullRequest: "create_pull_request"
        case .writeFile: "write_file"
        case .archiveWorkspace: "archive_workspace"
        case .sendPrompt: "send_prompt"
        case .createChat: "create_chat"
        case .setToolState: "set_tool_state"
        default: nil
        }
    }
}

/// The control of `id` under `root` is off, with `reason` as its tooltip.
@MainActor
private func a945cIsOff(_ root: NSView, _ id: String, _ reason: String) -> Bool {
    guard let control = find(root, id) as? NSControl else {
        Issue.record("no control \(id)")
        return false
    }
    return !control.isEnabled && control.toolTip == reason
}

/// The text view inside a `CodeView`: where the owner selects and copies.
@MainActor
private func a945cTextView(in view: NSView) -> NSTextView? {
    if let text = view as? NSTextView { return text }
    for child in view.subviews {
        if let text = a945cTextView(in: child) { return text }
    }
    return nil
}

private func a945cGit(unpushed: UInt32 = 0, behind: UInt32 = 0) -> PWGitState {
    var git = PWGitState()
    git.branch = "bern/standings-tie-break"
    git.unpushed = unpushed
    git.ahead = unpushed
    git.behind = behind
    return git
}

private func a945cDiff() -> PWCommandResult.OneOf_Result {
    var diff = PWWorkspaceDiff()
    diff.base = "origin/main"
    return .diff(diff)
}

private func a945cPrompt(_ send: PWSendPrompt) -> PWCommandResult.OneOf_Result {
    var status = PWPromptStatus()
    status.promptID = send.promptID
    return .prompt(status)
}

@MainActor @Test func a945c_aMovingOrMovedWorkspacesReviewShowsNothingThatSendsAndSaysWhy() async throws {
    try await withA35(drawer: .files, git: a945cGit(unpushed: 1, behind: 2), answer: { command in
        switch command.body {
        case .sendPrompt(let send): return a945cPrompt(send)
        case .diffWorkspace: return a945cDiff()
        case .listFiles: return .files(PWFileList())
        default: return nil
        }
    }) { bench in
        let root = bench.root
        bench.review.nameOfHostID = a945cNames
        bench.chat.nameOfHostID = a945cNames
        var port = PWListeningPort()
        port.port = 5173
        port.command = "vite"
        bench.review.ports = { _ in
            var ports = PortsState()
            ports.byWorkspace = [a35Workspace: [port]]
            return ports
        }
        let ready = bench.review.hosts()
        try await a35Until("Behind shows") { isShown(root, BehindID.rebase) }
        #expect(isOn(root, BehindID.rebase) && isOn(root, PullRequestBarID.push) && isOn(root, PullRequestBarID.create))
        let key = try #require(bench.review.key)

        for state in [PWWorkspaceState.moving, .moved] {
            let reason = a945cReason(state)
            a945cPut(bench, ready, state)
            // The header goes with the stream it shows: no Rebase, no Push, no Open PR, no port link.
            #expect(find(root, ReviewID.header) == nil, "\(state)")
            #expect(!isShown(root, BehindID.rebase) && !isShown(root, PullRequestBarID.push) && !isShown(root, PullRequestBarID.create))
            try await a35Until("the git stream is let go") { await bench.host.unsubscribed.contains("git:\(a35Workspace)") }
            // Each drawer says why, with no button.
            for drawer in [DrawerKind.files, .changes, .checks] {
                bench.window.show(drawer)
                bench.layout()
                let panel = try #require(bench.window.dock.panelView(drawer.rawValue))
                let when = state == .moving ? "during the move" : "here"
                #expect(text(panel, ReviewID.hintText) == "\(reason).", "\(drawer)")
                #expect(text(panel, DrawerHintView.detailID) == "Its \(drawer.title.lowercased()) are not read \(when).", "\(drawer)")
                #expect(find(panel, ReviewID.hintButton)?.isHidden == true, "\(drawer)")
            }
            // Called directly, each sends nothing and opens nothing.
            bench.review.send(BehindAction.rebase(prompt: Rebase.prompt(base: "origin/main")))
            bench.review.send(PullRequestBarAction.push)
            bench.review.send(PullRequestBarAction.createPullRequest)
            #expect(!bench.review.hasSheet, "\(state)")
            await bench.review.openPort(5173, of: key)
            #expect(bench.opened.isEmpty, "no forward, no page: \(state)")
        }

        // A host whose name holds ". " and ": " is named whole, in the hint's title.
        bench.review.nameOfHostID = { $0 == studio ? "Dr. Lee: Studio" : nil }
        bench.window.refresh()
        bench.window.show(.files)
        bench.layout()
        let files = try #require(bench.window.dock.panelView(DrawerKind.files.rawValue))
        #expect(text(files, ReviewID.hintText) == "Moved to Dr. Lee: Studio.")
        #expect(text(files, DrawerHintView.detailID) == "Its files are not read here.")
        bench.review.nameOfHostID = a945cNames

        // Ready again: the header and its buttons, and they send as before.
        a945cPut(bench, ready, nil)
        try await a35Until("Behind shows again") { isOn(root, BehindID.rebase) }
        #expect(isOn(root, PullRequestBarID.push) && isOn(root, PullRequestBarID.create))
        #expect(press(root, BehindID.rebase))
        try await a35Until("the prompt of Rebase is sent") { await a945cSends(bench).contains("send_prompt") }
        // The one command, after everything above: nothing was sent before it.
        #expect(await a945cSends(bench) == ["send_prompt"])
        await bench.review.openPort(5173, of: key)
        #expect(bench.opened == [URL(string: "http://localhost:5173")])
    }
}

@MainActor @Test func a945c_aSheetOpenedBeforeTheMoveKeepsWhatWasWrittenAndSendsNothing() async throws {
    let pushes = Shared(0)
    let originMoved = a35Error(.failedPrecondition, ReviewController.originMoved)
    try await withA35(drawer: .files, git: a945cGit(unpushed: 1), answer: { command in
        switch command.body {
        case .pushBranch:
            pushes.change { $0 += 1 }
            return pushes.value == 1 ? originMoved : .done(PWDone())
        case .createPullRequest:
            var pullRequest = PWPullRequest()
            pullRequest.number = 9
            pullRequest.url = "https://github.com/fitfight/fitfight/pull/9"
            return .pullRequest(pullRequest)
        case .diffWorkspace: return a945cDiff()
        case .listFiles: return .files(PWFileList())
        default: return nil
        }
    }) { bench in
        let root = bench.root
        bench.review.nameOfHostID = a945cNames
        let ready = bench.review.hosts()
        try await a35Until("Open PR shows") { isOn(root, PullRequestBarID.create) }

        // The sheet of a pull request: the owner writes, then the workspace begins to move.
        #expect(press(root, PullRequestBarID.create))
        bench.layout()
        let title = try #require(find(root, PullRequestSheetID.title) as? NSTextField)
        title.stringValue = "Ties share a rank"
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: title)
        #expect(isOn(root, PullRequestSheetID.create))
        for state in [PWWorkspaceState.moving, .moved] {
            a945cPut(bench, ready, state)
            #expect(bench.review.hasSheet, "the sheet stays")
            #expect(a945cIsOff(root, PullRequestSheetID.create, a945cReason(state)), "\(state)")
            #expect(isShown(root, PullRequestSheetID.problem) && text(root, PullRequestSheetID.problem) == a945cReason(state), "the reason in sight")
            #expect(!press(root, PullRequestSheetID.create))
            bench.review.send(PullRequestSheetAction.create(PullRequestDraft(title: "Ties share a rank", body: "", isDraft: false)))
            #expect((find(root, PullRequestSheetID.title) as? NSTextField)?.stringValue == "Ties share a rank", "what the owner wrote stays")
            #expect(isOn(root, PullRequestSheetID.cancel))
        }
        a945cPut(bench, ready, nil)
        #expect(isOn(root, PullRequestSheetID.create))
        #expect((find(root, PullRequestSheetID.create) as? NSControl)?.toolTip == nil)
        #expect(press(root, PullRequestSheetID.create))
        try await a35Until("the pull request is made") { !bench.review.hasSheet }

        // The push with force: origin moved, then the workspace begins to move.
        await bench.host.sendGit(a945cGit(unpushed: 1), of: a35Workspace)
        try await a35Until("Push shows") { isOn(root, PullRequestBarID.push) }
        #expect(press(root, PullRequestBarID.push))
        try await a35Until("the confirmation shows") { find(root, ForcePushID.push) != nil }
        for state in [PWWorkspaceState.moving, .moved] {
            a945cPut(bench, ready, state)
            #expect(a945cIsOff(root, ForcePushID.push, a945cReason(state)), "\(state)")
            #expect(isShown(root, ForcePushID.problem) && text(root, ForcePushID.problem) == a945cReason(state), "the reason in sight")
            // Off, it looks off: `raised` behind and its title in `mute`.
            let push = try #require(find(root, ForcePushID.push) as? NSButton)
            #expect(close(push.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, Theme.Color.mute))
            #expect(push.layer?.backgroundColor.flatMap(NSColor.init(cgColor:)).map { close($0, Theme.Color.raised) } == true)
            #expect(!press(root, ForcePushID.push))
            bench.review.send(ForcePushAction.forcePush)
            #expect(isOn(root, ForcePushID.cancel))
        }
        a945cPut(bench, ready, nil)
        #expect(isOn(root, ForcePushID.push) && !isShown(root, ForcePushID.problem))
        let push = try #require(find(root, ForcePushID.push) as? NSButton)
        #expect(close(push.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, Theme.Color.bg))
        #expect(press(root, ForcePushID.push))
        try await a35Until("the push with force is done") { !bench.review.hasSheet }
        #expect(await a945cSends(bench) == ["create_pull_request", "push_branch", "push_branch force"])
    }
}

@MainActor @Test func a945c_anEditorOfAWorkspaceThatMovedSavesNothingAndSaysWhy() async throws {
    try await withA35(answer: { command in
        switch command.body {
        case .readFile(let read): return a35File(read.path, "one\n", revision: "r1", withData: read.maxBytes > 0)
        case .writeFile(let write): return a35File(write.path, "", revision: "r2", written: true, withData: false)
        case .listFiles: return .files(PWFileList())
        case .diffWorkspace: return a945cDiff()
        default: return nil
        }
    }) { bench in
        let root = bench.root
        bench.review.nameOfHostID = a945cNames
        let ready = bench.review.hosts()
        bench.review.openFile("notes.txt", line: nil)
        try await a35Until("the editor has the file") { (find(root, ReviewID.editor) as? EditorView)?.text == "one\n" }
        let editor = try #require(find(root, ReviewID.editor) as? EditorView)
        try a35Type(editor, "one\ntwo\n")
        #expect(bench.review.editorIsDirty)

        // The workspace moves, then moved: the editor stays in the window with the owner's text, which can be
        // selected but not changed; Save and Reload are off, the notice says why, and a quit writes nothing.
        for state in [PWWorkspaceState.moving, .moved] {
            a945cPut(bench, ready, state)
            let shown = try #require(find(root, ReviewID.editor) as? EditorView, "the editor stays in the window: \(state)")
            #expect(shown === editor && shown.text == "one\ntwo\n")
            let code = try #require(find(shown, EditorID.code) as? CodeView)
            #expect(!code.isEditable, "\(state)")
            #expect(a945cTextView(in: code)?.isSelectable == true, "the text can be selected, and copied")
            for id in [EditorID.save, EditorID.reload, EditorID.saveAsNew] { #expect(!isOn(shown, id), "\(id) \(state)") }
            let notice = try #require(text(shown, EditorID.notice))
            #expect(notice.hasPrefix("\(a945cReason(state)). This copy is read-only"), "\(notice)")
            let left = await bench.review.saveUnsavedEditors()
            #expect(left?.path == "notes.txt", "\(state)")
            #expect(shown.text == "one\ntwo\n" && shown.isDirty)
        }

        // Ready again (a move that was cancelled): the reason goes, the code takes typing, and the save writes, as before.
        a945cPut(bench, ready, nil)
        #expect(editor.model.error.isEmpty && (find(editor, EditorID.code) as? CodeView)?.isEditable == true)
        #expect(text(editor, EditorID.notice)?.contains("read-only") != true)
        #expect(await bench.review.saveUnsavedEditors() == nil)
        #expect(await a945cSends(bench) == ["write_file"])
        let writes = await bench.commands { if case .writeFile(let write) = $0 { write } else { nil } }
        #expect(writes.first.map { String(decoding: $0.data, as: UTF8.self) } == "one\ntwo\n")
    }
}

@MainActor @Test func a945c_theToolsOfAMovedWorkspaceAreOffWithTheReasonAndChangeNothing() async throws {
    try await withA35(answer: { command in
        if case .diffWorkspace = command.body { return a945cDiff() }
        return nil
    }) { bench in
        bench.review.nameOfHostID = a945cNames
        var asked: [ToolsDrawerAction] = []
        bench.review.toolsAction = { asked.append($0) }
        let ready = bench.review.hosts()
        let bash = ToolsDrawerID.toggle("builtin:claude:Bash")
        let webSearch = ToolsDrawerID.menu("builtin:claude:WebSearch")
        @MainActor func panel() throws -> NSView {
            bench.window.show(.tools)
            bench.layout()
            return try #require(bench.window.dock.panelView("tools").flatMap { find($0, ReviewID.drawerBody) })
        }
        let first = try panel()
        #expect(isOn(first, bash) && isOn(first, webSearch))

        for state in [PWWorkspaceState.moving, .moved] {
            a945cPut(bench, ready, state)
            let tools = try panel()
            // Each switch and menu is off, with the reason; the rows still read.
            #expect(a945cIsOff(tools, bash, a945cReason(state)) && a945cIsOff(tools, webSearch, a945cReason(state)), "\(state)")
            #expect(find(tools, ToolsDrawerID.row("builtin:claude:Bash")) != nil)
            #expect(!press(tools, bash))
            // Sent anyway, by the view: nothing goes to the owner.
            (tools as? ToolsDrawerView)?.onAction?(.set(key: "builtin:claude:Bash", state: .off))
            #expect(asked.isEmpty, "\(state)")
        }

        // Ready again: on, with no tooltip, and a click asks as before.
        a945cPut(bench, ready, nil)
        let tools = try panel()
        #expect(isOn(tools, bash) && (find(tools, bash) as? NSControl)?.toolTip == nil)
        #expect(press(tools, bash))
        #expect(asked.count == 1)
    }
}

@MainActor @Test func a945c_theArchiveSheetOfAWorkspaceThatBeganToMoveSendsNothing() async throws {
    try await withA35(answer: { command in
        switch command.body {
        case .previewArchive: return .archivePreview(PWArchivePreview())
        case .diffWorkspace: return a945cDiff()
        default: return nil
        }
    }) { bench in
        let root = bench.root
        let archive = bench.window.archive
        archive.nameOfHostID = a945cNames
        let ready = bench.review.hosts()
        archive.open()
        try await a35Until("the preview fills the sheet") { archive.sheet?.plan != nil }
        bench.layout()
        #expect(isOn(root, ArchiveSheetID.archive))

        for state in [PWWorkspaceState.moving, .moved] {
            a945cPut(bench, ready, state)
            #expect(archive.hasSheet)
            #expect(a945cIsOff(root, ArchiveSheetID.archive, a945cReason(state)), "\(state)")
            #expect(isShown(root, ArchiveSheetID.problem) && text(root, ArchiveSheetID.problem) == a945cReason(state), "the reason in sight")
            // The menu item "Archive Workspace…" is off, its tooltip the reason of the move.
            #expect(archive.blocked == a945cReason(state))
            #expect(!press(root, ArchiveSheetID.archive))
            archive.send(ArchiveSheetAction.archive([]))
            #expect(archive.sheet?.isArchiving == false)
            #expect(isOn(root, ArchiveSheetID.cancel))
        }

        a945cPut(bench, ready, nil)
        #expect(isOn(root, ArchiveSheetID.archive) && (find(root, ArchiveSheetID.archive) as? NSControl)?.toolTip == nil)
        #expect(press(root, ArchiveSheetID.archive))
        try await a35Until("the archive is sent") { await a945cSends(bench) == ["archive_workspace"] }
    }
}

@MainActor @Test func a945c_theReviewSaysWhyInTheWordsOfTheChat() throws {
    let window = try FixtureDock.chat()
    window.chat.nameOfHostID = { ["host-studio": "Studio", "host-home": "Home Mac"][$0] }
    window.review.nameOfHostID = window.chat.nameOfHostID
    let base = window.chat.hosts()
    let cases: [(PWWorkspaceState, PWWorkspaceStep, String, String, String?)] = [
        (.moving, .unspecified, "host-studio", "", "Moving to Studio"),
        (.moved, .unspecified, "host-studio", "", "Moved to Studio"),
        (.moved, .unspecified, "host-gone", "", "Moved to another host"),
        (.moving, .unspecified, "", "", "Moving to another host"),
        (.moving, .moveIn, "", "host-home", "Moving here from Home Mac"),
        (.moving, .moveIn, "", "host-gone", "Moving here"),
        (.ready, .unspecified, "host-studio", "", nil),
    ]
    for (state, step, movedTo, cameFrom, words) in cases {
        let hosts = base.map { host in
            var host = host
            host.work.workspaces = host.work.workspaces.map { workspace in
                guard workspace.workspaceID == Fixture.chatWorkspaceID else { return workspace }
                var changed = workspace
                changed.state = state
                changed.step = step
                changed.movedToHostID = movedTo
                changed.cameFromHostID = cameFrom
                return changed
            }
            return host
        }
        window.chat.hosts = { hosts }
        window.review.hosts = { hosts }
        let key = ReviewController.Key(hostID: Fixture.workHostID, workspaceID: Fixture.chatWorkspaceID)
        #expect(window.review.movedReason(key) == words, "\(state) \(step)")
        #expect(window.chat.movedReason(ofWorkspace: Fixture.chatWorkspaceID, onHost: Fixture.workHostID) == words, "\(state) \(step)")
    }
}
