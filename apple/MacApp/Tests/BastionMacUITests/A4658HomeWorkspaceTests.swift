import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private struct A4658Replies: Sendable {
    let creating: BNWorkspace
    let ready: BNWorkspace
    let first: BNChat

    init(project: String) {
        let id = BastionID.make()
        var space = BNWorkspace.with {
            $0.workspaceID = id
            $0.projectID = project
            $0.createdMs = 50
            $0.state = .creating
        }
        creating = space
        space.name = "alpine"
        space.branch = "feature/alpine"
        space.state = .ready
        ready = space
        first = .with {
            $0.chatID = BastionID.make()
            $0.workspaceID = id
            $0.createdMs = 60
            $0.agent = "claude"
            $0.model = "one"
            $0.account = "a"
            $0.state = .idle
        }
    }

    func reply(_ command: BNCommand) -> BNCommandResult.OneOf_Result? {
        switch command.body {
        case .createWorkspace: .workspace(creating)
        case .createChat: .chat(first)
        case .sendPrompt(let prompt): .prompt(.with { $0.promptID = prompt.promptID; $0.state = .accepted })
        default: nil
        }
    }
}

@MainActor
private struct A4658Visit {
    let app: AppModel
    let peer: A35Host
    let board: DashboardController
    let start: HomeWorkspaceStart
    let replies: A4658Replies
    let selected: Shared<Bool>
    static let text = "  Please fix the cafe\u{301}.\nKeep the sign.  "

    static func run(_ test: @MainActor (Self) async throws -> Void) async throws {
        try await a4530App { app, peer, setting, defaults in
            let ref = setting.scope.ref
            let dock = try #require(app.host as? DockAppHost)
            let owner = dock.controller
            owner.attachDashboard()
            let board = try #require(owner.dashboard)
            let model = board.model
            model.registeredApp = { [weak app] in app }
            model.layout = { .classic }
            app.appIsActive = { true }
            app.hosts[ref.hostID]?.work.agents = [.with {
                $0.agentID = "claude"; $0.name = "Claude"; $0.kind = .claude; $0.builtIn = true
            }]
            app.chat.chatSettings = ChatSettings(defaults: defaults)
            app.chat.setModelList(.with { $0.models = [.with { $0.id = "one"; $0.name = "One" }] },
                                  ofAgent: "claude", onHost: ref.hostID)
            let catalog = try #require(ProjectChatDefaults(ref, app: app))
            catalog.save(model: "claude/one", in: app.chat.chatSettings)
            let work = NeedsYouWork(model: model, source: .app(app))
            NeedsYouWork.register(work, for: model)
            dock.window?.setContentSize(NSSize(width: 920, height: 1350))
            owner.home.show(page: .overview)
            board.view.layoutSubtreeIfNeeded()
            let id = AgentsProject.ID(hostID: ref.hostID, projectID: ref.projectID)
            model.titleProject = id
            model.noteNeedsYouWindow(visible: true)
            app.render()
            model.refresh()
            model.objectWillChange.send()
            let item = try #require(HomeProjectSummary.make(hosts: work.source.hosts(), machines: work.source.machines(),
                                                           rows: []).first { $0.id == id })
            let selected = Shared(true)
            try await a35Until("mounted project actions") {
                board.view.layoutSubtreeIfNeeded()
                return board.isInHome && !PageCover.isCovered(board.view, in: board.view.visibleRect)
                    && app.work.homeProject(item.project, in: model)?.canCreate == true
            }
            let workspace = HomeWorkspaceStart(item, controller: app.work, model: model, selected: { selected.value })
            let start = try #require(workspace)
            let replies = A4658Replies(project: ref.projectID)
            await peer.set { replies.reply($0) }
            await start.prepare()
            try #require(start.option?.id == "claude/one")
            defer { start.dismiss() }
            try await test(Self(app: app, peer: peer, board: board, start: start, replies: replies, selected: selected))
            #expect(dock.window?.isVisible == false)
        }
    }

    func review() throws -> HomeWorkspaceStart.Review {
        start.edit(Self.text)
        start.showReview()
        return try #require(start.review)
    }

    func writes() async -> [BNCommand.OneOf_Body] {
        await peer.commands.compactMap { command in
            switch command.body {
            case .createWorkspace, .createChat, .sendPrompt: command.body
            default: nil
            }
        }
    }

    func node(_ key: String, label: String) -> AnyObject? {
        board.view.layoutSubtreeIfNeeded()
        var pending: [AnyObject] = [board.view]
        var seen = [ObjectIdentifier: AnyObject]()
        while let value = pending.popLast() {
            guard seen.updateValue(value, forKey: ObjectIdentifier(value)) == nil else { continue }
            if value.accessibilityIdentifier?() == "home.projects." + key || value.accessibilityLabel?() == label { return value }
            pending += ((value.accessibilityChildren?() ?? nil) ?? []).map { $0 as AnyObject }
        }
        return nil
    }
}

@MainActor @Suite(.serialized)
struct A4658HomeWorkspaceTests {
    @Test func a4658_mountedComposerKeepsBlankCreationAndDoesNotSendOnOpen() async throws {
        let application: NSObject = NSApplication.shared
        let key = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let previous = application.perform(NSSelectorFromString("accessibilityAttributeValue:"), with: key)?.takeUnretainedValue() as? Bool ?? false
        let set = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        _ = application.perform(set, with: NSNumber(value: true), with: key)
        defer { _ = application.perform(set, with: NSNumber(value: previous), with: key) }
        try await A4658Visit.run { scene in
            try await a35Until("the first message action") { scene.node("compose", label: "What should we build?") != nil }
            #expect(scene.node("create", label: "New workspace…") != nil)
            let action = try #require(scene.node("compose", label: "What should we build?"))
            try #require(action.accessibilityPerformPress?() == true)
            try await a35Until("the first message editor") { scene.node("message", label: "First message") != nil }
            #expect(scene.node("reviewMessage", label: "Review…") != nil)
            #expect(scene.node("sendMessage", label: "Create and send") == nil)
            #expect(await scene.writes().isEmpty)
        }
    }

    @Test func a4658_reviewBindsTheExactMessageToTheFirstReadyChat() async throws {
        try await A4658Visit.run { scene in
            let start = scene.start, peer = scene.peer, replies = scene.replies
            let old = try scene.review()
            start.back(old)
            #expect(start.draft.utf8.elementsEqual(A4658Visit.text.utf8))
            let current = try scene.review()
            start.confirm(old)
            #expect(await scene.writes().isEmpty)
            start.confirm(current)
            start.confirm(current)
            try await a35Until("creation reply") { start.phase == .setup }
            await peer.sendHost(.workspaceUpserted(replies.creating))
            try await a35Until("creating snapshot") {
                scene.app.hosts["studio"]?.work.workspaces.contains(replies.creating) == true
            }
            #expect(await scene.writes().count == 1)
            await peer.sendHost(.workspaceUpserted(replies.ready))
            try await a35Until("first chat reply") { start.phase == .waiting }
            #expect(await scene.writes().count == 2)
            await peer.sendHost(.chatUpserted(replies.first))
            try await a35Until("one completed send") { scene.app.work.creatingFromHome == nil }
            let sent = await scene.writes()
            try #require(sent.count == 3)
            guard case .createWorkspace(let create) = sent[0], case .createChat(let chat) = sent[1],
                  case .sendPrompt(let prompt) = sent[2] else { Issue.record("Unexpected command order"); return }
            #expect(create.projectID == replies.ready.projectID && create.groupID.isEmpty)
            #expect(chat.workspaceID == replies.ready.workspaceID && chat.agent == "claude" && chat.model == "one")
            #expect(prompt.chatID == replies.first.chatID && BastionID.isValid(prompt.promptID))
            #expect(prompt.blocks.count == 1 && prompt.blocks[0].text.utf8.elementsEqual(A4658Visit.text.utf8))
            #expect(start.phase == .sent && start.draft.isEmpty)
            let shown = ShownChat(hostID: "studio", workspaceID: replies.ready.workspaceID, chatID: replies.first.chatID)
            #expect(scene.app.chat.shown == shown && !scene.board.isInHome)
        }
    }

    @Test func a4658_anOldReviewCannotUseAnotherLoginAgentProjectOrVisit() async throws {
        try await A4658Visit.run { scene in
            let start = scene.start, app = scene.app
            start.edit(" \n")
            #expect(!start.canReview)
            start.edit(String(repeating: "é", count: Limits.promptTextMaxBytes))
            #expect(!start.canReview)
            let shown = try scene.review()
            let original = try #require(app.hosts["studio"])
            for change: (inout AppModel.Host) -> Void in [
                { $0.state.epoch = 77 }, { $0.work.projects[0].originURL += "/other" },
                { $0.work.projects[0].createdMs += 1 }, { $0.work.agents[0].command = ["replacement"] },
                { $0.work.organizations[0].accounts = [.with { $0.agent = "claude"; $0.name = "other" }] }
            ] {
                var replacement = original
                change(&replacement)
                app.hosts["studio"] = replacement
                start.confirm(shown)
                #expect(start.phase == .editing)
                app.hosts["studio"] = original
            }
            scene.selected.value = false
            start.confirm(shown)
            scene.selected.value = true
            app.chat.reconnected("studio")
            #expect(start.options.isEmpty)
            start.confirm(shown)
            scene.board.model.appRegistered()
            #expect(!start.sameTarget)
            #expect(await scene.writes().isEmpty)
        }
    }

    @Test(arguments: ["selection", "setup", "agent", "epoch", "competing chat", "wrong account", "disconnect", "receipt"])
    func a4658_stopsBeforeTheNextWriteAndNeverRepeatsAnUncertainSend(_ problem: String) async throws {
        try await A4658Visit.run { scene in
            let start = scene.start, peer = scene.peer, replies = scene.replies
            let original = scene.app.work.selectedWorkspaceID
            let shown = try scene.review()
            await peer.set { command in
                switch command.body {
                case .createChat where problem == "wrong account":
                    var wrong = replies.first
                    wrong.account = "unknown"
                    return .chat(wrong)
                case .sendPrompt where problem == "receipt":
                    return .prompt(.with { $0.promptID = BastionID.make(); $0.state = .accepted })
                default: return replies.reply(command)
                }
            }
            if problem == "disconnect" {
                await peer.hold { if case .sendPrompt = $0.body { true } else { false } }
            }
            start.confirm(shown)
            try await a35Until("workspace reply") { start.phase == .setup }
            var space = replies.ready
            if problem == "selection" { scene.selected.value = false }
            if problem == "setup" { space.state = .failed }
            await peer.sendHost(.workspaceUpserted(space))
            let early = problem == "selection" || problem == "setup"
            if !early && problem != "wrong account" {
                try await a35Until("waiting for the first chat") { start.phase == .waiting }
                if problem == "agent" { scene.app.hosts["studio"]?.work.agents.removeAll() }
                if problem == "epoch" { scene.app.hosts["studio"]?.state.epoch = 9 }
                var listed = replies.first
                if problem == "competing chat" { listed.chatID = BastionID.make() }
                await peer.sendHost(.chatUpserted(listed))
                if problem == "disconnect" {
                    try await a35Until("the only message has reached the wire") { await scene.writes().count == 3 }
                    await peer.cut(1)
                }
            }
            try await a35Until("the attempt stopped") { scene.app.work.creatingFromHome == nil }
            start.confirm(shown)
            let uncertain = problem == "disconnect" || problem == "receipt"
            let expected = early ? 1 : (uncertain ? 3 : 2)
            #expect(await scene.writes().count == expected)
            #expect(start.phase == .stopped && start.issue != nil)
            #expect(start.draft == A4658Visit.text && start.review == nil)
            #expect(scene.app.work.selectedWorkspaceID == original && scene.board.isInHome)
            if uncertain { #expect(start.issue?.contains("Delivery was not confirmed") == true) }
        }
    }

    @Test func a4658_cancelWhileSettingUpRetiresTheQueuedMessage() async throws {
        try await A4658Visit.run { scene in
            let shown = try scene.review()
            scene.start.confirm(shown)
            try await a35Until("setup started") { scene.start.phase == .setup }
            scene.start.interrupt()
            await scene.peer.sendHost(.workspaceUpserted(scene.replies.ready))
            try await a35Until("releasing Home creation") { scene.app.work.creatingFromHome == nil }
            #expect(scene.start.phase == .stopped && scene.start.draft == A4658Visit.text)
            #expect(await scene.writes().count == 1)
        }
    }
}
