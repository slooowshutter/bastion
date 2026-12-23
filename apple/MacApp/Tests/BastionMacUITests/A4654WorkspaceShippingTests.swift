import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Suite(.serialized)
struct A4654WorkspaceShippingTests {
    private let create = "Create pull request…"
    private let review = "Review pull request…"
    private let merge = "Review merge…"

    private func open(_ dock: DockAppHost, _ id: String) throws -> NSMenu {
        dock.rootView.layoutSubtreeIfNeeded()
        let panel = try #require(dock.workShell.view.list as? WorkPanelView)
        let row = try #require(find(panel, panel.layoutShown == .notion ? SidebarID.row(id) : WorkID.row(id)))
        let window = try #require(row.window)
        let event = try #require(NSEvent.mouseEvent(
            with: .rightMouseDown, location: row.convert(CGPoint(x: 8, y: 8), to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        return try #require(row.menu(for: event))
    }

    private func choose(_ title: String, in menu: NSMenu) throws {
        let item = try #require(menu.item(withTitle: title))
        try #require(item.isEnabled)
        menu.performActionForItem(at: menu.index(of: item))
    }

    private func titles(_ menu: NSMenu) -> [String] {
        menu.items.map(\.title).filter { [create, review, merge].contains($0) }
    }

    private func publish(_ stage: BNWorkspaceStage, in app: AppModel, for selection: WorkSelection) throws -> BNGitState {
        let host = selection.hostID, id = selection.workspace.workspaceID
        let login = try #require(app.hosts[host]?.work.organizations.first?.gitLoginID)
        app.hosts[host]?.work.gitLogins = [.with {
            $0.gitLoginID = login
            $0.state = .loggedIn
            $0.account = "studio"
        }]
        let url = "https://github.com/studio/alpine/pull/12"
        var progress = a1712Progress(id, stage, .you, next: "Review", left: [
            ("agent_done", .done), ("committed", .done), ("questions", .done),
            ("pr_open", stage == .readyForPr ? .notDone : .done), ("merge", .notDone)
        ])
        var git = BNGitState.with { $0.branch = selection.workspace.branch; $0.ahead = 2 }
        if stage != .readyForPr {
            for index in progress.left.indices where ["pr_open", "merge"].contains(progress.left[index].id) {
                progress.left[index].url = url
            }
            git.pullRequest.state = .open
            git.pullRequest.number = 12
            git.pullRequest.url = url
            git.pullRequest.mergeState = stage == .readyToMerge ? "CLEAN" : "BLOCKED"
            if stage == .inReview {
                git.pullRequest.checksPending = 1
                progress.left.append(.with { $0.id = "ci"; $0.state = .notDone; $0.url = url })
            }
        }
        app.hosts[host]?.work.progress[id] = progress
        app.review.receive(.state(workspaceID: id, git), from: host)
        return git
    }

    private func noShippingCommands(_ commands: [BNCommand]) {
        for command in commands {
            switch command.body {
            case .readPullRequest, .refreshPullRequest, .preparePullMerge, .confirmPullMerge, .mergePullRequest,
                 .pushBranch, .createPullRequest, .readBranchCommits, .checkWorkspaceCommand, .sendPrompt, .openTerminal:
                Issue.record("Review from the workspace menu must only open Checks")
            default: break
            }
        }
    }

    @Test func a4654_threeVerifiedStepsOpenOnlyChecksOnTheSelectedWorkspace() async throws {
        try await a4530App(withChat: true) { app, peer, _, _ in
            let dock = try #require(app.host as? DockAppHost)
            dock.controller.feed.attach(app)
            dock.window?.setContentSize(NSSize(width: 1920, height: 900))
            let selected = try #require(app.work.selected)
            let chat = try #require(app.chat.shown)
            let id = selected.workspace.workspaceID
            let show = app.review.openDrawer
            var opened = [DrawerKind]()
            app.review.openDrawer = { kind in opened.append(kind); show(kind) }
            app.review.openURL = { _ in Issue.record("Unexpected browser") }
            app.review.sendPrompt = { _, _ in Issue.record("Unexpected prompt") }
            for (stage, title) in [(BNWorkspaceStage.readyForPr, create), (.inReview, review), (.readyToMerge, merge)] {
                _ = try publish(stage, in: app, for: selected)
                let menu = try open(dock, id)
                #expect(menu.items.first?.title == "Rename…")
                #expect(titles(menu) == [title])
                let item = try #require(menu.item(withTitle: title))
                #expect(item.keyEquivalent.isEmpty)
                #expect(item.accessibilityHelp()?.contains("Checks") == true)
                let count = opened.count
                try choose(title, in: menu)
                try choose(title, in: menu)
                try await a35Until("Checks for this branch") { opened.count > count }
                dock.rootView.layoutSubtreeIfNeeded()
                #expect(opened.count == count + 1 && opened.last == .checks)
                #expect(dock.shownDrawers.contains(.checks))
                #expect(app.work.selected == selected && app.chat.shown == chat)
            }
            #expect(opened == [.checks, .checks, .checks])
            noShippingCommands(await peer.commands)
        }
    }

    @Test func a4654_progressCannotOverrideMissingConflictingOrLockedGitEvidence() async throws {
        try await a4530App { app, peer, _, _ in
            let dock = try #require(app.host as? DockAppHost)
            dock.controller.feed.attach(app)
            let selected = try #require(app.work.selected)
            let host = selected.hostID, id = selected.workspace.workspaceID
            let git = try publish(.readyToMerge, in: app, for: selected)
            let ready = try open(dock, id)
            try #require(titles(ready) == [merge])
            for edit: (inout BNGitState) -> Void in [
                { $0.branch = "wrong" }, { $0.noOrigin = true }, { $0.prError = "Unavailable" }, { $0.clearPullRequest() },
                { $0.pullRequest.number = 13 }, { $0.pullRequest.url = "https://github.com/studio/other/pull/12" },
                { $0.pullRequest.state = .draft }, { $0.pullRequest.conflicts = true },
                { $0.pullRequest.mergeState = "BLOCKED" }, { $0.pullRequest.reviewDecision = "CHANGES_REQUESTED" },
                { $0.pullRequest.checksPending = 1 }, { $0.pullRequest.checksFailed = 1 }, { $0.pullRequest.checksPassed = 1 },
                { $0.pullRequest.checks = [.with { $0.state = .failed }] }
            ] {
                var changed = git
                edit(&changed)
                app.review.receive(.state(workspaceID: id, changed), from: host)
                let menu = try open(dock, id)
                #expect(titles(menu).isEmpty)
            }
            var draft = try publish(.readyForPr, in: app, for: selected)
            draft.unpushed = 1
            app.review.receive(.state(workspaceID: id, draft), from: host)
            let push = try open(dock, id)
            #expect(titles(push).isEmpty)
            noShippingCommands(await peer.commands)
        }
    }

    @Test func a4654_retainedClickRechecksTheMenuCoverAndBothObservations() async throws {
        try await a4530App { app, peer, _, _ in
            let dock = try #require(app.host as? DockAppHost)
            dock.controller.feed.attach(app)
            let selected = try #require(app.work.selected)
            let host = selected.hostID, id = selected.workspace.workspaceID
            let git = try publish(.readyToMerge, in: app, for: selected)
            let original = try #require(app.hosts[host])
            let other = try #require(original.work.workspaces.first { $0.workspaceID != id })
            var opened = [DrawerKind]()
            app.review.openDrawer = { opened.append($0) }
            let old = try open(dock, id)
            let inactive = try open(dock, other.workspaceID)
            #expect(titles(inactive).isEmpty)
            try choose(merge, in: old)
            for edit: (inout AppModel.Host) -> Void in [
                { $0.state.epoch = 2 }, { $0.welcomeHostID = BastionID.make() },
                { $0.work.projects[0].createdMs += 1 }, { $0.work.gitLogins.removeAll() },
                { $0.work.gitLogins.append(original.work.gitLogins[0]) },
                { $0.work.progress[id]?.left.removeAll() }, { $0.work.progress[id]?.updatedMs += 1 }
            ] {
                let menu = try open(dock, id)
                var changed = original
                edit(&changed)
                app.hosts[host] = changed
                try choose(merge, in: menu)
                app.hosts[host] = original
            }
            let covered = try open(dock, id)
            let cover = NSView(frame: dock.rootView.bounds)
            dock.rootView.addSubview(cover)
            try choose(merge, in: covered)
            cover.removeFromSuperview()
            let expired = try open(dock, id)
            var changed = git
            changed.pullRequest.checksPending = 1
            app.review.receive(.state(workspaceID: id, changed), from: host)
            app.review.receive(.state(workspaceID: id, git), from: host)
            try choose(merge, in: expired)
            let fresh = try open(dock, id)
            try choose(merge, in: fresh)
            try await a35Until("fresh review") { !opened.isEmpty }
            #expect(opened == [.checks])
            noShippingCommands(await peer.commands)
        }
    }
}
