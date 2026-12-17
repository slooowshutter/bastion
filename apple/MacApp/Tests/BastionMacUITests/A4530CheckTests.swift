import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

// A35's scripted Git stream with a verified machine ID and a protocol 2 project.
private struct CheckMac4530: TransportDialer {
    let id = BastionID.make()
    let peer = A35Host()
    let snapshot: BNHostSnapshot

    func dial() async throws -> any Transport {
        Link(mac: self, base: try await A962bDialer(host: peer).dial())
    }

    struct Link: Transport {
        let mac: CheckMac4530
        let base: any Transport
        func send(_ frame: Data) async throws { try await base.send(frame) }
        func close() async { await base.close() }
        func receive() async throws -> Data? {
            guard let frame = try await base.receive() else { return nil }
            guard case .message(var reply) = try FrameCodec.decodeFromHost(frame) else { return frame }
            switch reply.body {
            case .welcome:
                reply.welcome.protocol = Limits.protocolVersion
                reply.welcome.hostID = mac.id
                reply.welcome.features = ["terminals", "workspaces"]
            case .resumeReset:
                reply.resumeReset.epoch = 1
                if case .host = reply.resumeReset.state { reply.resumeReset.host.snapshot = mac.snapshot }
            default: return frame
            }
            return try FrameCodec.encode(reply)
        }
    }
}

@MainActor
func a4530App(withChat: Bool = false, _ test: @MainActor (AppModel, A35Host, ProjectRunSetting, UserDefaults) async throws -> Void) async throws {
    let org = BastionID.make(), ref = ProjectSettingsRef(hostID: "studio", projectID: BastionID.make())
    let space = BastionID.make()
    let mac = CheckMac4530(snapshot: .with {
        $0.organizations = [.with {
            $0.organizationID = org; $0.name = "Studio"; $0.createdMs = 1; $0.gitLoginID = BastionID.make()
        }]
        $0.projects = [.with {
            $0.projectID = ref.projectID; $0.organizationID = org; $0.kind = .git; $0.name = "Alpine"; $0.createdMs = 2
            $0.originURL = "https://github.com/studio/alpine.git"; $0.settings.baseBranch = "main"
        }]
        $0.workspaces = [space, BastionID.make()].map { id in
            .with {
                $0.workspaceID = id; $0.projectID = ref.projectID; $0.state = .ready; $0.createdMs = 3
                $0.name = id == space ? "Guide" : "Summit"; $0.branch = id == space ? "feature" : "another"
                $0.portBase = id == space ? 5173 : 5193
            }
        }
        if withChat {
            $0.chats = [.with {
                $0.chatID = BastionID.make(); $0.workspaceID = space; $0.title = "Changes"
                $0.agent = "claude"; $0.state = .idle; $0.createdMs = 4
            }]
        }
    })
    await mac.peer.setGit(.with { $0.branch = "feature"; $0.ahead = 1 }, of: space)
    try await withFixApp { app, dock in
        app.dialer = { _ in mac }
        var record = try #require(app.hosts["rec-box"]?.record)
        record.id = ref.hostID
        record.name = "Studio Mac"
        record.firstHostID = mac.id
        try await app.addHost(record)
        try await a35Until("paired project") { ProjectPreferenceScope(ref, app: app) != nil }
        dock.controller.dashboard?.model.registeredApp = { [weak app] in app }
        app.work.show(workspaceID: space, onHost: ref.hostID)
        app.work.send(ProjectSettingsAction.choose(hostID: ref.hostID, projectID: ref.projectID))
        dock.controller.home.leave()
        if !app.work.isListOpen { app.work.toggleList() }
        dock.window?.setContentSize(NSSize(width: 1060, height: 760))
        dock.rootView.layoutSubtreeIfNeeded()
        try await a35Until("review has the current branch") { app.review.git?.ahead == 1 }
        if let chat = mac.snapshot.chats.first {
            app.chat.show(chat.chatID, inWorkspace: space)
            app.render()
            try #require(app.chat.shown == ShownChat(hostID: ref.hostID, workspaceID: space, chatID: chat.chatID))
        }
        let scope = try #require(ProjectPreferenceScope(ref, app: app))
        let setting = try #require(ProjectRunSetting(scope, app: app, check: true))
        let defaults = try #require(app.chat.defaults)
        app.projectCheck.confirm = { _ in Issue.record("Unexpected check"); return false }
        try await test(app, mac.peer, setting, defaults)
        for command in await mac.peer.commands {
            switch command.body {
            case .updateProject, .openTerminal, .runWorkspaceCommand, .createPullRequest, .pushBranch:
                Issue.record("The reviewed check must not change shared settings, open a terminal or publish")
            default: break
            }
        }
    }
}

@MainActor @Suite(.serialized)
struct A4530CheckTests {
    private let command = "example-check --workspace"
    private let head = String(repeating: "a", count: 40)
    private let base = String(repeating: "b", count: 40)

    private func observe(_ host: A35Host, head: Shared<String>, pass: Bool = true, reads: Shared<Int>? = nil) async {
        let base = base
        await host.set { request in
            switch request.body {
            case .readBranchCommits(let target):
                reads?.change { $0 += 1 }
                return .branchCommits(.with {
                    $0.target = target; $0.head = head.value; $0.base = base; $0.remoteBase = true
                    $0.commits = [.with { $0.sha = head.value; $0.committedMs = 1_000; $0.subject = "Feature" }]
                })
            case .checkWorkspaceCommand: return pass ? .done(BNDone()) : a35Error(.toolFailed, "private output")
            case .sendPrompt(let message): return .prompt(.with { $0.promptID = message.promptID; $0.state = .accepted })
            default: return nil
            }
        }
    }

    private func calls(_ host: A35Host) async -> [String] {
        await host.commands.compactMap {
            switch $0.body {
            case .readBranchCommits: "read"
            case .checkWorkspaceCommand: "check"
            default: nil
            }
        }
    }

    private func sentPrompts(_ host: A35Host) async -> [BNSendPrompt] {
        await host.commands.compactMap { if case .sendPrompt(let message) = $0.body { message } else { nil } }
    }

    @Test func a4530_noCheckThenCancelFailureAndFreshReview() async throws {
        try await a4530App(withChat: true) { app, peer, setting, defaults in
            var prompts: [String] = []
            app.review.sendPrompt = { text, _ in prompts.append(text) }
            let prompt = try #require(WorkspaceAction.createPullRequest.prompt(base: "main", number: 0))
            let click = { app.review.send(PullRequestBarAction.run(.createPullRequest)) }
            click()
            try await a35Until("existing prompt") { prompts == [prompt] }
            #expect(await calls(peer).isEmpty)
            setting.save(command, in: defaults)
            var dialogs = 0
            var notices: [String] = []
            app.review.notice = { notices.append($0) }
            app.projectCheck.confirm = { alert in
                dialogs += 1
                #expect(alert.buttons.first?.keyEquivalent == "\r")
                #expect(alert.buttons.last?.keyEquivalent == "")
                for text in ["Studio Mac", "feature", head] { #expect(alert.informativeText.contains(text)) }
                if dialogs <= 3 {
                    let view = (alert.accessoryView as? NSScrollView)?.documentView as? NSTextView
                    #expect(view?.string == command && view?.isEditable == false)
                }
                return dialogs != 1
            }
            await observe(peer, head: Shared(head), pass: false)
            click()
            try await a35Until("cancelled review") { dialogs == 1 }
            #expect(await calls(peer) == ["read"])
            click()
            try await a35Until("failure reported") { !notices.isEmpty }
            #expect(!notices.joined().contains("private output"))
            #expect(dialogs == 2 && prompts == [prompt])
            await observe(peer, head: Shared(head))
            await peer.hold { if case .checkWorkspaceCommand = $0.body { true } else { false } }
            click()
            try await a35Until("check awaiting receipt") { await calls(peer).count == 5 }
            click()
            #expect(dialogs == 3 && prompts == [prompt])
            let id = try #require(app.work.selectedWorkspaceID)
            await peer.sendGit(.with {
                $0.branch = "feature"; $0.ahead = 1; $0.fetchedMs = 7; $0.linesAdded = 2; $0.linesRemoved = 1
            }, of: id)
            try await a35Until("background Git facts refreshed") { app.review.git?.fetchedMs == 7 }
            await peer.release()
            try await a35Until("owner confirmed the prompt") { await sentPrompts(peer).count == 1 }
            let messages = await sentPrompts(peer)
            #expect(dialogs == 4 && prompts == [prompt])
            #expect(messages.first?.chatID == app.chat.shown?.chatID)
            #expect(messages.first?.blocks == [.with { $0.text = prompt }])
            #expect(await calls(peer) == ["read", "read", "check", "read", "check", "read"])
            let checks = await peer.commands.filter { if case .checkWorkspaceCommand = $0.body { true } else { false } }
            #expect(Set(checks.map(\.commandID)).count == 2)
            let sent = try #require(checks.last?.checkWorkspaceCommand)
            #expect(sent.head == head && sent.base == base && sent.run.command == command)
            #expect(sent.run.target.workspaceID == app.work.selectedWorkspaceID)
        }
    }

    @Test(arguments: ["cancel prompt", "changed head", "changed command", "left workspace", "lost receipt", "changed action", "changed chat"])
    func a4530_checkCannotAuthorizeAnotherVisitOrRevision(_ scenario: String) async throws {
        try await a4530App(withChat: true) { app, peer, setting, defaults in
            setting.save(command, in: defaults)
            let current = Shared(head)
            await observe(peer, head: current)
            var prompts: [String] = []
            var notices: [String] = []
            var dialogs = 0
            app.review.sendPrompt = { text, _ in prompts.append(text) }
            app.review.notice = { notices.append($0) }
            app.projectCheck.confirm = { _ in
                dialogs += 1
                if dialogs == 1 && scenario == "changed command" {
                    setting.save("different", in: defaults)
                    setting.save(command, in: defaults)
                }
                if dialogs == 2 && scenario == "changed head" { current.value = String(repeating: "c", count: 40) }
                return dialogs != 2 || scenario != "cancel prompt"
            }
            let held = ["left workspace", "lost receipt", "changed action", "changed chat"].contains(scenario)
            if held { await peer.hold { if case .checkWorkspaceCommand = $0.body { true } else { false } } }
            let selected = try #require(app.work.selected)
            let id = selected.workspace.workspaceID
            app.review.send(PullRequestBarAction.run(.createPullRequest))
            if held {
                try await a35Until("awaiting Check") { await calls(peer).count == 2 }
                switch scenario {
                case "left workspace":
                    let other = try #require(app.hosts[selected.hostID]?.work.workspaces.first { $0.workspaceID != id })
                    app.work.show(workspaceID: other.workspaceID, onHost: selected.hostID)
                    app.work.show(workspaceID: id, onHost: selected.hostID)
                case "changed action":
                    await peer.sendGit(.with { $0.branch = "feature"; $0.uncommitted = 1 }, of: id)
                    try await a35Until("commit is now the next action") { app.review.git?.uncommitted == 1 }
                    await peer.sendGit(.with { $0.branch = "feature"; $0.ahead = 1 }, of: id)
                    try await a35Until("Create PR is available again") { app.review.git?.ahead == 1 }
                case "changed chat":
                    app.hosts[selected.hostID]?.work.chats[0].createdMs += 1
                default:
                    await peer.cut(1)
                }
                if scenario != "lost receipt" { await peer.release() }
            }
            if scenario == "cancel prompt" {
                try await a35Until("declined the prompt") { dialogs == 2 }
            } else {
                try await a35Until("interrupted check") { !notices.isEmpty }
            }
            #expect(prompts.isEmpty)
            #expect(await sentPrompts(peer).isEmpty)
            #expect(dialogs == (scenario == "cancel prompt" || scenario == "changed head" ? 2 : 1))
            let expected = switch scenario {
            case "changed command": ["read"]
            case "changed head": ["read", "check", "read"]
            default: ["read", "check"]
            }
            #expect(await calls(peer) == expected)
        }
    }

    @Test func a4530_noChatRequiresAnExplicitChoiceBeforeChecking() async throws {
        try await a4530App { app, peer, setting, defaults in
            setting.save(command, in: defaults)
            var title = ""
            app.projectCheck.confirm = { alert in title = alert.messageText; return true }
            app.review.send(PullRequestBarAction.run(.createPullRequest))
            try await a35Until("guidance to choose a chat") { !title.isEmpty }
            #expect(title.contains("Select a chat"))
            #expect(await calls(peer).isEmpty)
            #expect(await sentPrompts(peer).isEmpty)
            for packet in await peer.commands {
                if case .createChat = packet.body { Issue.record("Check cannot create an unreviewed destination") }
            }
        }
    }

    @Test func a4530_anEarlierQueuedActionChangesTheChatVisit() async throws {
        try await a4530App(withChat: true) { app, peer, setting, defaults in
            setting.save(command, in: defaults)
            let reads = Shared(0)
            await observe(peer, head: Shared(head), reads: reads)
            let chat = app.chat
            let selected = try #require(chat.shown)
            let link = try #require(chat.connection(selected.hostID))
            let original = chat.selection
            defer { chat.selection = original }
            var queued = false
            var changed = false
            // Take the place just ahead of the prompt after the final branch read. The earlier
            // action reselects this chat, leaving the same IDs on screen but a different visit.
            chat.selection = {
                if reads.value == 2 && !queued {
                    queued = true
                    _ = chat.enqueue(on: link, ofHost: selected.hostID, checking: {
                        chat.show(selected.chatID, inWorkspace: selected.workspaceID)
                        changed = true
                        return true
                    }) { _ in () }
                }
                return original()
            }
            var notices: [String] = []
            app.review.notice = { notices.append($0) }
            app.projectCheck.confirm = { _ in true }
            app.review.send(PullRequestBarAction.run(.createPullRequest))
            try await a35Until("the queued prompt was refused") { changed && !notices.isEmpty }
            #expect(await calls(peer) == ["read", "check", "read"])
            #expect(await sentPrompts(peer).isEmpty)
        }
    }

    @Test func a4530_aLostPromptReplyIsNeverReplayed() async throws {
        try await a4530App(withChat: true) { app, peer, setting, defaults in
            setting.save(command, in: defaults)
            await observe(peer, head: Shared(head))
            await peer.hold { if case .sendPrompt = $0.body { true } else { false } }
            let link = setting.scope.machine.connection
            let before = try #require(await link.chatActionGeneration)
            var notices: [String] = []
            app.review.notice = { notices.append($0) }
            app.projectCheck.confirm = { _ in true }
            app.review.send(PullRequestBarAction.run(.createPullRequest))
            try await a35Until("the Mac received the prompt") { await sentPrompts(peer).count == 1 }
            await peer.cut(1)
            try await a35Until("the owner is warned about the uncertain prompt") {
                notices.contains { $0.contains("Check the chat") }
            }
            try await a35Until("a new connection to the same Mac") {
                guard let after = await link.chatActionGeneration else { return false }
                return after != before
            }
            await peer.release()
            #expect(await calls(peer) == ["read", "check", "read"])
            #expect(await sentPrompts(peer).count == 1)
        }
    }
}
