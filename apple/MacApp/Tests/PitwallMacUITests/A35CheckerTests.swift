import AppKit
import Foundation
import PitwallKit
import Testing

@testable import PitwallMacUI

// The checker of card A35. Each test shows one finding and fails on the
// code of the card (head 4a2d5b7). The host is the scripted one of
// `A35Support.swift`.

private func files(_ paths: [String]) -> PWCommandResult.OneOf_Result {
    var list = PWFileList()
    list.entries = paths.map { path in
        var entry = PWFileEntry()
        entry.path = path
        entry.kind = .file
        return entry
    }
    return .files(list)
}

private let noDiff: PWCommandResult.OneOf_Result = {
    var diff = PWWorkspaceDiff()
    diff.base = "origin/main"
    return .diff(diff)
}()

private func git(unpushed: UInt32 = 0, behind: UInt32 = 0, noOrigin: Bool = false) -> PWGitState {
    var state = PWGitState()
    state.branch = "bern/standings-tie-break"
    state.unpushed = unpushed
    state.ahead = unpushed
    state.behind = behind
    state.noOrigin = noOrigin
    return state
}

/// Changes what the host list says, for the three controllers, and draws again.
@MainActor
private func changeWork(_ bench: A35Bench, _ change: (inout WorkState) -> Void) {
    var hosts = bench.review.hosts()
    for index in hosts.indices where hosts[index].chip.id == Fixture.workHostID { change(&hosts[index].work) }
    let fixed = hosts
    bench.window.work.hosts = { fixed }
    bench.chat.hosts = { fixed }
    bench.review.hosts = { fixed }
    bench.window.work.changed()
    bench.layout()
}

@MainActor
private func textView(of editor: EditorView) -> NSTextView? {
    func search(_ view: NSView) -> NSTextView? {
        if let view = view as? NSTextView, view.string == editor.text { return view }
        for child in view.subviews {
            if let hit = search(child) { return hit }
        }
        return nil
    }
    return find(editor, EditorID.code).flatMap(search)
}

/// Types at the end of the file, as the owner does: the code view sends `textChanged`.
@MainActor
private func typeAtEnd(_ editor: EditorView, _ string: String) throws {
    let view = try #require(textView(of: editor))
    view.insertText(string, replacementRange: NSRange(location: (view.string as NSString).length, length: 0))
}

// MARK: - 1. The files of the owner

/// What the owner types while a save is on its way is thrown away when the
/// answer comes: the editor puts the text that it sent back into the code
/// view, and says "Saved".
@MainActor @Test func a35check_whatTheOwnerTypesWhileASaveIsOnItsWayStays() async throws {
    let disk = Shared((text: "one\n", revision: "r1"))
    try await withA35(answer: { command in
        switch command.body {
        case .readFile(let read): return a35File(read.path, disk.value.text, revision: disk.value.revision, withData: read.maxBytes > 0)
        case .writeFile(let write):
            disk.value = (String(decoding: write.data, as: UTF8.self), "r2")
            return a35File(write.path, "", revision: "r2", written: true, withData: false)
        case .listFiles: return files(["notes.txt"])
        case .diffWorkspace: return noDiff
        default: return nil
        }
    }) { bench in
        let shell = bench.shell
        bench.review.openEditor("notes.txt")
        try await a35Until("the editor has the file") { (find(shell, ShellID.cover) as? EditorView)?.text == "one\n" }
        let editor = try #require(find(shell, ShellID.cover) as? EditorView)
        try typeAtEnd(editor, "two\n")
        #expect(editor.text == "one\ntwo\n" && bench.review.editorIsDirty)

        // The save waits at the host (a slow link). The owner goes on typing.
        await bench.host.hold { if case .writeFile = $0.body { true } else { false } }
        #expect(press(shell, EditorID.save))
        try await a35Until("the write is at the host") { await bench.commands { if case .writeFile(let write) = $0 { write } else { nil } }.count == 1 }
        try typeAtEnd(editor, "three\n")
        #expect(editor.text == "one\ntwo\nthree\n")
        await bench.host.release()
        try await a35Until("the save is done") { !editor.model.isSaving && editor.model.document?.revision == "r2" }

        #expect(disk.value.text == "one\ntwo\n")
        #expect(editor.text == "one\ntwo\nthree\n", "the line typed during the save is gone from the editor")
        #expect(bench.review.editorIsDirty, "the editor says that everything is saved")
    }
}

/// The poll saw a change on disk while the text was clean, and reads the
/// file again. What the owner types before that read answers is replaced:
/// CONTRACTS-6.md 3.6 says the editor never replaces what the owner typed.
@MainActor @Test func a35check_aReloadAfterThePollDoesNotReplaceWhatTheOwnerTypedMeanwhile() async throws {
    let disk = Shared((text: "one\n", revision: "r1"))
    try await withA35(answer: { command in
        switch command.body {
        case .readFile(let read): return a35File(read.path, disk.value.text, revision: disk.value.revision, withData: read.maxBytes > 0)
        case .listFiles: return files(["notes.txt"])
        case .diffWorkspace: return noDiff
        default: return nil
        }
    }) { bench in
        let shell = bench.shell
        bench.review.openEditor("notes.txt")
        try await a35Until("the editor has the file") { (find(shell, ShellID.cover) as? EditorView)?.text == "one\n" }
        let editor = try #require(find(shell, ShellID.cover) as? EditorView)

        // An agent writes the file. The whole read that follows the poll is slow.
        disk.value = ("theirs\n", "r2")
        await bench.host.hold { if case .readFile(let read) = $0.body { read.maxBytes > 0 } else { false } }
        bench.review.pollOpenFile()
        try await a35Until("the second whole read is at the host") {
            await bench.commands { if case .readFile(let read) = $0, read.maxBytes > 0 { read } else { nil } }.count == 2
        }
        try typeAtEnd(editor, "mine\n")
        #expect(editor.text == "one\nmine\n" && bench.review.editorIsDirty)
        await bench.host.release()
        try await a35Until("the read was used") { editor.model.document?.revision == "r2" || editor.model.diskChanged }

        #expect(editor.text == "one\nmine\n", "what the owner typed was replaced by the file on disk")
        #expect(editor.model.diskChanged, "the editor does not say \"Changed on disk\"")
    }
}

// MARK: - 3. The `git:` stream and the push

/// A `git:` stream that the host ends (its worktree is gone, git does not
/// run) is asked again at once, for ever: `receive(.ended)` clears
/// `watched` and calls `changed()`, the owner draws, `follow()` subscribes
/// again. The comment in the code says "not in a loop".
@MainActor @Test func a35check_aGitStreamThatTheHostEndsIsNotAskedAgainInALoop() async throws {
    try await withA35(drawer: .checks, git: git(unpushed: 1), answer: { command in
        if case .diffWorkspace = command.body { return noDiff }
        return nil
    }) { bench in
        let shell = bench.shell
        try await a35Until("the stream is subscribed") { await bench.host.subscribed.contains("git:\(a35Workspace)") }
        await bench.host.endGit(of: a35Workspace, message: "this workspace has no worktree")
        try await Task.sleep(for: .seconds(1))
        let asked = await bench.host.subscribed.filter { $0 == "git:\(a35Workspace)" }.count
        let diffs = await bench.commands { if case .diffWorkspace(let diff) = $0 { diff } else { nil } }.count
        #expect(asked <= 2, "the app subscribed \(asked) times in one second, and asked for the diff \(diffs) times")
        _ = shell
    }
}

/// While the force confirmation is open, "Next Unread" (cmd-J) or a click
/// on a notification shows another workspace (`WorkController.show` asks
/// no sheet). The answer of the push is then dropped with `isPushing` left
/// true in the sheet: "Cancel" and Escape do nothing, and the sheet stays
/// over the window for good.
@MainActor @Test func a35check_theForceConfirmationCanBeClosedAfterTheWorkspaceChanged() async throws {
    let answer = Shared<PWCommandResult.OneOf_Result?>(a35Error(.failedPrecondition, ReviewController.originMoved))
    try await withA35(git: git(unpushed: 2), answer: { command in
        switch command.body {
        case .pushBranch: return answer.value
        case .diffWorkspace: return noDiff
        default: return nil
        }
    }) { bench in
        let shell = bench.shell
        try await a35Until("Push shows") { isShown(shell, PullRequestBarID.push) }
        #expect(press(shell, PullRequestBarID.push))
        try await a35Until("the confirmation shows") { find(shell, ForcePushID.push) != nil }

        await bench.host.hold { if case .pushBranch = $0.body { true } else { false } }
        #expect(press(shell, ForcePushID.push))
        try await a35Until("the push with force is at the host") { await bench.commands { if case .pushBranch(let push) = $0 { push } else { nil } }.count == 2 }
        // As `AppModel.showChat` does for "Next Unread" and a notification.
        bench.window.work.show(workspaceID: "ws-strava", onHost: Fixture.workHostID)
        answer.value = .done(PWDone())
        await bench.host.release()
        try await Task.sleep(for: .milliseconds(300))

        bench.review.send(ForcePushAction.cancel)
        #expect(!bench.review.hasSheet, "the sheet of a push that is done cannot be closed")
    }
}

/// "Push" shows for a project that the engine never pushes (no origin, or
/// an origin that is not GitHub: CONTRACTS-6.md 5.1): `unpushed` counts
/// against the base there, so the button is always on and can only fail.
@MainActor @Test func a35check_pushIsNotOfferedForAProjectWithNoOrigin() async throws {
    try await withA35(git: git(unpushed: 2, noOrigin: true), answer: { command in
        if case .diffWorkspace = command.body { return noDiff }
        return nil
    }) { bench in
        let shell = bench.shell
        changeWork(bench) { work in
            for index in work.projects.indices where work.projects[index].projectID == "p-fitfight" { work.projects[index].originURL = "" }
        }
        try await a35Until("the state of the branch is read") { bench.review.git?.unpushed == 2 }
        bench.review.render()
        bench.layout()
        #expect(!isShown(shell, PullRequestBarID.push), "a button that can only answer \"this project has no GitHub origin\"")
    }
}

// MARK: - 4. The account and the limit

/// Two clicks on "Rebase" in a workspace with no chat make two chats, each
/// with the prompt: two agents rebase one worktree at the same time.
@MainActor @Test func a35check_twoClicksOnRebaseMakeOneChatAndSendOnePrompt() async throws {
    let made = Shared(0)
    try await withA35(git: git(behind: 2), answer: { command in
        switch command.body {
        case .sendPrompt(let send):
            var status = PWPromptStatus()
            status.promptID = send.promptID
            return .prompt(status)
        case .createChat(let create):
            made.change { $0 += 1 }
            var chat = PWChat()
            chat.chatID = "chat-made-\(made.value)"
            chat.workspaceID = create.workspaceID
            chat.createdMs = 99
            return .chat(chat)
        case .diffWorkspace: return noDiff
        default: return nil
        }
    }) { bench in
        let shell = bench.shell
        changeWork(bench) { work in work.chats.removeAll { $0.workspaceID == a35Workspace } }
        #expect(bench.chat.shown == nil, "the workspace has no chat")
        try await a35Until("Behind shows") { isShown(shell, BehindID.rebase) }
        #expect(press(shell, BehindID.rebase))
        #expect(press(shell, BehindID.rebase))
        try await a35Until("a prompt was sent") { await bench.commands { if case .sendPrompt(let send) = $0 { send } else { nil } }.count >= 1 }
        try await Task.sleep(for: .milliseconds(300))
        let chats = await bench.commands { if case .createChat(let create) = $0 { create } else { nil } }.count
        let prompts = await bench.commands { if case .sendPrompt(let send) = $0 { send } else { nil } }
        #expect(chats == 1, "\(chats) chats were made")
        #expect(prompts.count == 1, "the prompt went to \(prompts.map(\.chatID))")
    }
}

/// With a chat on the screen, two clicks send the rebase prompt twice.
@MainActor @Test func a35check_twoClicksOnRebaseSendOnePromptToTheChatOnTheScreen() async throws {
    try await withA35(git: git(behind: 2), answer: { command in
        switch command.body {
        case .sendPrompt(let send):
            var status = PWPromptStatus()
            status.promptID = send.promptID
            return .prompt(status)
        case .diffWorkspace: return noDiff
        default: return nil
        }
    }) { bench in
        let shell = bench.shell
        try await a35Until("Behind shows") { isShown(shell, BehindID.rebase) }
        #expect(press(shell, BehindID.rebase))
        #expect(press(shell, BehindID.rebase))
        try await a35Until("a prompt was sent") { await bench.commands { if case .sendPrompt(let send) = $0 { send } else { nil } }.count >= 1 }
        try await Task.sleep(for: .milliseconds(300))
        let prompts = await bench.commands { if case .sendPrompt(let send) = $0 { send } else { nil } }.count
        #expect(prompts == 1, "the rebase prompt was sent \(prompts) times")
    }
}

/// A chat waits at a limit of account "Claude Max 1". The owner moves it
/// with the account pill of the composer (or "Continue on" answers with
/// `update_chat` done and `retry_chat` refused). The engine changes the
/// account and keeps `LIMIT_WAIT` (decision 26). The line then names the
/// new account as the one at its limit, and offers every account but the
/// one the chat is on: nothing starts the turn there.
@MainActor @Test func a35check_aChatMovedByThePillWhileItWaitsAtALimitCanGoOn() async throws {
    try await withA35(answer: { command in
        switch command.body {
        case .updateChat(let update):
            var chat = PWChat()
            chat.chatID = update.chatID
            chat.account = update.account
            return .chat(chat)
        case .diffWorkspace: return noDiff
        default: return nil
        }
    }) { bench in
        let shell = bench.shell
        let chatID = Fixture.chatIDs[0]
        @MainActor func setAccount(_ account: String) {
            changeWork(bench) { work in
                for index in work.chats.indices where work.chats[index].chatID == chatID {
                    work.chats[index].account = account
                    work.chats[index].state = .limitWait
                }
            }
        }
        setAccount("Claude Max 1")
        var record = try #require(bench.review.hosts().flatMap(\.work.chats).first { $0.chatID == chatID })
        try await a35Until("the chat is watched") { await bench.host.subscribed.contains("session:\(chatID)") }
        bench.chat.sampleState = { _ in nil }
        await bench.host.resetSession(record)
        try await a35Until("the stream started") { bench.chat.model?.state.chat.account == "Claude Max 1" }
        var changed = PWSessionStateChanged()
        changed.state = .limitWait
        var event = PWAgentEvent()
        event.seq = 1
        event.turnID = "t1"
        event.body = .sessionState(changed)
        await bench.host.sendSession(event, of: chatID)
        try await a35Until("the limit line shows") { find(shell, LimitWaitID.text) != nil }
        bench.layout()
        #expect(text(shell, LimitWaitID.text)?.hasPrefix("Account Claude Max 1 is at its limit.") == true)
        #expect(isOn(shell, LimitWaitID.continueOn("Claude Max 2")))

        // The pill of the composer: "Claude Max 2", confirmed.
        bench.chat.send(ComposerAction.pickAccount("Claude Max 2"))
        bench.layout()
        #expect(press(shell, AccountChangeID.confirm))
        try await a35Until("the sheet closes") { !bench.chat.hasSheet }
        // What `chat_upserted` says after: the new account, still `LIMIT_WAIT`.
        record.account = "Claude Max 2"
        setAccount("Claude Max 2")
        bench.chat.render()
        bench.layout()
        try await Task.sleep(for: .milliseconds(200))

        let retries = await bench.commands { if case .retryChat(let retry) = $0 { retry } else { nil } }.count
        let offers = isOn(shell, LimitWaitID.continueOn("Claude Max 2"))
        #expect(retries == 1 || offers, "no `retry_chat` was sent, and no button starts the turn on Claude Max 2")
        #expect(text(shell, LimitWaitID.text)?.hasPrefix("Account Claude Max 2 is at its limit.") != true, "the line names the account that the owner just chose as the one at its limit")
    }
}

// MARK: - 2. The forward

/// A forward whose port stopped listening on the host keeps its listener
/// on this Mac, and its link is gone from the header: the owner cannot
/// stop it, and it counts in `FORWARDS_MAX` ("Stop one first").
@MainActor @Test func a35check_aForwardWhosePortStoppedListeningCanBeStopped() async throws {
    try await withA35 { bench in
        let shell = bench.shell
        var ports = PortsState()
        bench.review.ports = { _ in ports }
        var listening = PWWorkspacePorts()
        listening.workspaceID = a35Workspace
        var port = PWListeningPort()
        port.port = 5173
        port.command = "vite"
        listening.ports = [port]
        var message = PWHostMessage()
        message.hostEvent.event = .workspacePorts(listening)
        PortsStore.reduce(&ports, message)
        bench.review.forwardTarget = { _, workspaceID, port in
            ForwardTarget(socketURL: URL(string: "ws://127.0.0.1:9/v1/socket")!, deviceID: "device-1", token: "token-1", workspaceID: workspaceID, port: port)
        }
        bench.review.render()
        await bench.review.openPort(5173)
        #expect(await bench.review.forwarder.forwards.count == 1)

        // The dev server ends on the host.
        listening.ports = []
        message.hostEvent.event = .workspacePorts(listening)
        PortsStore.reduce(&ports, message)
        bench.review.render()
        bench.layout()
        try await Task.sleep(for: .milliseconds(300))
        let open = await bench.review.forwarder.forwards.count
        #expect(open == 0 || find(shell, PortLinksID.link(5173)) != nil, "\(open) forward listens on this Mac with no link to stop it")
    }
}

// MARK: - 6. Every blocked state has a next step with a button

/// The Checks drawer of a branch with no pull request, in a project whose
/// organization has no GitHub login: "This branch has no pull request."
/// and nothing else. The next step (the login of the organization) is not
/// said and has no button.
@MainActor @Test func a35check_theChecksDrawerWithNoGitHubLoginSaysWhatToDo() async throws {
    try await withA35(drawer: .checks, git: git(unpushed: 1), answer: { command in
        if case .diffWorkspace = command.body { return noDiff }
        return nil
    }) { bench in
        let shell = bench.shell
        changeWork(bench) { work in
            for index in work.organizations.indices { work.organizations[index].gitLoginID = "" }
        }
        try await a35Until("the state of the branch is read") { bench.review.git != nil }
        bench.review.render()
        bench.layout()
        let shows = labels(find(shell, ShellID.drawerBody) ?? shell)
        #expect(isShown(shell, ReviewID.hintButton), "the drawer shows: \(shows)")
    }
}

/// The Checks drawer when the `git:` stream ended, and the drawers of a
/// workspace whose setup failed ("…show when its setup is done").
@MainActor @Test func a35check_theDrawersOfAStreamThatEndedAndOfAFailedWorkspaceHaveAButton() async throws {
    try await withA35(drawer: .checks, answer: { command in
        if case .diffWorkspace = command.body { return noDiff }
        return nil
    }) { bench in
        let shell = bench.shell
        try await a35Until("the stream is subscribed") { await bench.host.subscribed.contains("git:\(a35Workspace)") }
        await bench.host.endGit(of: a35Workspace, message: "this workspace has no worktree")
        try await a35Until("the drawer says so") { labels(shell).contains { $0.contains("was not read") } }
        bench.layout()
        #expect(isShown(shell, ReviewID.hintButton), "\"The state of the branch was not read\" has no button")

        changeWork(bench) { work in
            for index in work.workspaces.indices where work.workspaces[index].workspaceID == a35Workspace {
                work.workspaces[index].state = .failed
            }
        }
        bench.layout()
        #expect(text(shell, ReviewID.hintText)?.contains("when its setup is done") != true, "a failed setup is never done")
        #expect(isShown(shell, ReviewID.hintButton))
    }
}
