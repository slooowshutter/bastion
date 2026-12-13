import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

// A35's host negotiates protocol 1. Its existing scripted command and
// disconnect paths also exercise the current protocol with this welcome.
private struct A3538Dialer: TransportDialer {
    let host: A35Host
    func dial() async throws -> any Transport { Link(host: host, id: await host.accept()) }

    struct Link: Transport {
        let host: A35Host
        let id: Int
        func close() async { await host.cut(id) }
        func send(_ frame: Data) async throws { try await host.received(id, frame) }
        func receive() async throws -> Data? {
            guard let frame = await host.next(id) else { return nil }
            guard case .message(var message) = try FrameCodec.decodeFromHost(frame),
                  case .welcome = message.body else { return frame }
            message.welcome.protocol = Limits.protocolVersion
            return try FrameCodec.encode(message)
        }
    }
}

private let a3538Git = BNGitState.with {
    $0.branch = "bern/standings-tie-break"
    $0.pullRequest.number = 131
    $0.pullRequest.state = .open
    $0.pullRequest.url = "https://github.com/fitfight/fitfight/pull/131"
    $0.pullRequest.reviewDecision = "CHANGES_REQUESTED"
    $0.pullRequest.checks = [.with { $0.name = "Lint"; $0.state = .passed }]
}

private let a3538Notes = BNPullRequestDetails.with {
    $0.pullRequest = a3538Git.pullRequest
    $0.reviews = [.with {
        $0.author = "Ana"
        $0.body = "Check [edge cases](https://example.com)."
        $0.state = "CHANGES_REQUESTED"
    }]
    $0.comments = [.with { $0.author = "Lee"; $0.body = "Use a deterministic sort." }]
    $0.cut = true
}

@MainActor private final class A3538Window {
    let window: FixtureDock
    let host = A35Host()
    let connection: Connection
    let notes = Shared(a3538Notes)
    var opened: [String] = []
    var root: NSView { window.root }

    init() throws {
        window = try FixtureDock.chat(drawer: .checks)
        connection = Connection(dialer: A3538Dialer(host: host), credentials: .init(deviceID: "mac", token: "", build: "fixture"),
                                timing: ConnectionTiming(pingInterval: 30, handshakeTimeout: 5, probeTimeout: 0.2, reconnectDelays: [0]))
        window.review.reviewChat = window.chat
        window.review.openReviewChat = { [weak self] chat, workspace in
            self?.opened.append(chat)
            self?.window.chat.show(chat, inWorkspace: workspace)
            self?.window.refresh()
        }
    }

    func run(_ body: @MainActor (A3538Window) async throws -> Void) async throws {
        let notes = notes
        await host.setGit(a3538Git, of: a35Workspace)
        await host.set { command in
            switch command.body {
            case .readPullRequest: return .pullRequestDetails(notes.value)
            case .sendPrompt(let request): return .prompt(.with { $0.promptID = request.promptID; $0.state = .accepted })
            case .diffWorkspace: return .diff(BNWorkspaceDiff())
            default: return nil
            }
        }
        await connection.start()
        do {
            try await a35Until("the test host is ready") { await self.connection.chatActionGeneration != nil }
            window.connect(connection, review: true)
            try await a35Until("the branch has an open request") { self.window.review.git == a3538Git }
            window.root.layoutSubtreeIfNeeded()
            try #require(find(root, "review.activity.toggle") != nil)
            try await body(self)
        } catch {
            await window.review.stop()
            await connection.stop()
            throw error
        }
        await window.review.stop()
        await connection.stop()
    }

    func choose() async throws {
        try #require(press(root, "review.activity.toggle"))
        try await a35Until("activity loaded") { find(self.root, "review.activity.chat.0") != nil || self.status != "Reading review activity…" }
        try #require(press(root, "review.activity.chat.0"))
        try #require(find(root, "review.activity.confirm") != nil)
    }

    func confirm() throws { try #require(press(root, "review.activity.confirm")) }
    var status: String? { text(root, "review.activity.status") }

    var reads: [BNReadPullRequest] {
        get async { await host.commands.compactMap { if case .readPullRequest(let read) = $0.body { read } else { nil } } }
    }

    var prompts: [BNSendPrompt] {
        get async { await host.commands.compactMap { if case .sendPrompt(let send) = $0.body { send } else { nil } } }
    }
}

@MainActor @Test func a3538_checksReadsInertNotesAndOnlyAsksTheChosenChatAfterExplicitConfirmation() async throws {
    try await A3538Window().run { app in
        let chat = Fixture.chatIDs[2]
        app.window.chat.setDraft("An unfinished draft", of: chat)
        #expect(await app.reads.isEmpty)
        try #require(press(app.root, "review.activity.toggle"))
        try await a35Until("the activity loaded") { app.status != "Reading review activity…" }
        #expect(text(app.root, "review.activity.author.0")?.contains("Ana") == true)
        #expect(text(app.root, "review.activity.note.0") == a3538Notes.reviews[0].body)
        #expect(text(app.root, "review.activity.comment.0") == a3538Notes.comments[0].body)
        #expect(find(app.root, "review.activity.cut") != nil)
        #expect(find(app.root, "review.activity.confirm") == nil)
        #expect(findAll(app.root, prefix: "review.activity.chat.").count == 1)
        try #require(press(app.root, "review.activity.chat.0"))
        let prompt = try #require(text(app.root, "review.activity.prompt"))
        #expect(prompt.contains("#131") && prompt.contains("Do not edit files"))
        #expect(!prompt.contains("Ana") && !prompt.contains("edge cases") && !prompt.contains("example.com") && !prompt.contains("deterministic"))
        let destination = try #require(text(app.root, "review.activity.destination"))
        #expect(destination.contains("Tie badge copy") && destination.contains("Standings tie-break"))
        #expect(await app.prompts.isEmpty)
        app.root.layoutSubtreeIfNeeded()
        let panel = try #require(find(app.root, "review.activity.toggle")?.superview)
        #expect(panel.frame.height > 0)
        Attachment.record(try Snapshotter.png(of: panel, size: panel.bounds.size), named: "a3538-review.png")
        try app.confirm()
        #expect(!press(app.root, "review.activity.confirm"))
        try await a35Until("the chosen chat opened") { app.opened == [chat] || app.status?.contains("changed") == true }
        #expect(app.opened == [chat])
        #expect(app.window.chat.shown?.chatID == chat)
        #expect(app.window.chat.draft(of: chat) == "An unfinished draft")
        #expect(await app.reads.map(\.workspaceID) == [a35Workspace, a35Workspace])
        let sends = await app.prompts
        try #require(sends.count == 1)
        #expect(sends[0].chatID == chat && !sends[0].promptID.isEmpty && sends[0].blocks.count == 1 && sends[0].blocks[0].text == prompt)
    }
}

@MainActor @Test func a3538_onlyAnIdleUniqueRootAndACurrentReviewCanBeChosen() async throws {
    try await A3538Window().run { app in
        let owner = app.window.review
        let target = try #require(ReviewActivityTarget.current(owner))
        let candidate = try #require(target.choices(owner).first)
        var variants = [BNChat]()
        for change: (inout BNChat) -> Void in [
            { $0.parentChatID = "child" }, { $0.state = .running }, { $0.state = .limitWait }, { $0.state = .exited },
            { $0.queued = 1 }, { $0.pendingApprovals = 1 }, { $0.retry = BNApiRetry() },
            { $0.continueAtReset = "wait" }, { $0.workspaceID = "another" },
        ] {
            var record = candidate
            change(&record)
            variants.append(record)
        }
        let original = owner.hosts
        for records in variants.map({ [$0] }) + [[candidate, candidate]] {
            var hosts = original()
            for index in hosts.indices where hosts[index].chip.id == Fixture.workHostID { hosts[index].work.chats = records }
            let fixed = hosts
            owner.hosts = { fixed }
            app.window.chat.hosts = { fixed }
            #expect(target.choices(owner).isEmpty)
        }
        owner.hosts = original
        app.window.chat.hosts = original
        for state in ["PENDING", "APPROVED", "DISMISSED", ""] {
            var notes = a3538Notes
            notes.reviews[0].state = state
            #expect(!target.actionable(notes))
        }
        try await app.choose()
        app.notes.change { $0.reviews[0].body = "Changed" }
        try app.confirm()
        try await a35Until("the newer review blocks this action") { app.status?.contains("changed") == true }
        #expect(await app.prompts.isEmpty)
    }
}

@MainActor @Test func a3538_changedSelectionAndClosedDrawerCannotSendAfterTheDetailsReturn() async throws {
    for change in ["chat", "workspace", "request", "host", "login", "closed"] {
        try await A3538Window().run { app in
            try await app.choose()
            await app.host.hold { if case .readPullRequest = $0.body { true } else { false } }
            try app.confirm()
            try await a35Until("waiting for current details") { await app.reads.count == 2 }
            let owner = app.window.review
            switch change {
            case "chat":
                var hosts = owner.hosts()
                for index in hosts.indices { hosts[index].work.chats = [] }
                let fixed = hosts
                app.window.chat.hosts = { fixed }
            case "workspace": owner.selection = { nil }
            case "request": app.notes.change { $0.pullRequest.number += 1 }
            case "host": owner.connection = { _ in nil }
            case "login":
                var hosts = owner.hosts()
                for index in hosts.indices { hosts[index].work.gitLogins = [] }
                let fixed = hosts
                owner.hosts = { fixed }
            default:
                app.window.show(nil)
                app.window.refresh()
            }
            await app.host.release()
            if change == "closed" {
                app.window.show(.checks)
                app.window.refresh()
                try await app.choose()
            } else {
                try await a35Until("the target changed") { app.status?.contains("changed") == true }
            }
            #expect(await app.prompts.isEmpty)
            #expect(app.opened.isEmpty)
        }
    }
}

@MainActor @Test func a3538_changedGenerationAndLostAnswerNeverReplayOrNavigate() async throws {
    for loseAnswer in [false, true] {
        try await A3538Window().run { app in
            try await app.choose()
            let generation = try #require(await app.connection.chatActionGeneration)
            if loseAnswer {
                await app.host.hold { if case .sendPrompt = $0.body { true } else { false } }
                try app.confirm()
                try await a35Until("one prompt arrived") { await app.prompts.count == 1 }
            }
            await app.host.cut(1)
            try await a35Until("the Mac reconnected") {
                if let epoch = await app.connection.chatActionGeneration { return epoch != generation }
                return false
            }
            if !loseAnswer { try app.confirm() }
            try await a35Until("the owner sees the failure") { app.status?.contains(loseAnswer ? "not confirmed" : "changed") == true }
            #expect(await app.prompts.count == (loseAnswer ? 1 : 0))
            #expect(app.opened.isEmpty)
        }
    }
}

@MainActor @Test func a3538_emptyRefusedAndOldHostsOfferNoPrompt() async throws {
    try await A3538Window().run { app in
        app.notes.change { $0.reviews = []; $0.comments = [] }
        try #require(press(app.root, "review.activity.toggle"))
        try await a35Until("no feedback") { find(app.root, "review.activity.empty") != nil }
        #expect(find(app.root, "review.activity.chat.0") == nil)
        try #require(press(app.root, "review.activity.toggle"))
        await app.host.set { _ in a35Error(.failedPrecondition, "untrusted diagnostic") }
        try #require(press(app.root, "review.activity.toggle"))
        try await a35Until("review unavailable") { app.status?.contains("login") == true }
        #expect(app.status?.contains("diagnostic") == false)
        #expect(await app.prompts.isEmpty)
    }
    var noChecks = a3538Git
    noChecks.pullRequest.checks = []
    try await withA35(drawer: .checks, git: noChecks) { bench in
        try await a35Until("the old host shows an open request without CI") { bench.review.git == noChecks }
        bench.layout()
        #expect(find(bench.root, "review.activity.toggle")?.isHiddenOrHasHiddenAncestor == false)
        try #require(press(bench.root, "review.activity.toggle"))
        try await a35Until("the Mac needs an update") { text(bench.root, "review.activity.status")?.contains("Update") == true }
        let commands = await bench.host.commands
        #expect(!commands.contains { if case .readPullRequest = $0.body { true } else { false } })
    }
}

@MainActor @Test func a3538_aDismissedConfirmationCannotRetargetOrNavigateOnLateAcceptance() async throws {
    try await A3538Window().run { app in
        let owner = app.window.review
        var hosts = owner.hosts()
        let other = BNChat.with {
            $0.chatID = "second-review"
            $0.workspaceID = a35Workspace
            $0.title = "Another chat"
            $0.state = .idle
            $0.agent = "claude"
        }
        for index in hosts.indices where hosts[index].chip.id == Fixture.workHostID { hosts[index].work.chats.append(other) }
        let fixed = hosts
        owner.hosts = { fixed }
        app.window.chat.hosts = { fixed }
        try await app.choose()
        let old = try #require(find(app.root, "review.activity.confirm") as? SheetFootButton)
        try #require(press(app.root, "review.activity.chat.1"))
        old.onPress?()
        #expect(find(app.root, "review.activity.confirm") != nil)
        #expect(await app.reads.count == 1)
        await app.host.hold { if case .sendPrompt = $0.body { true } else { false } }
        try app.confirm()
        try await a35Until("the request was sent") { await app.prompts.count == 1 }
        try #require(press(app.root, "review.activity.toggle"))
        try #require(press(app.root, "review.activity.toggle"))
        await app.host.release()
        try await a35Until("the answer arrived and the new disclosure loaded") {
            find(app.root, "review.activity.chat.1") != nil
        }
        try #require(press(app.root, "review.activity.chat.1"))
        #expect(app.status?.contains("Sent") == true)
        #expect(find(app.root, "review.activity.confirm") == nil)
        #expect(app.opened.isEmpty)
        #expect(await app.prompts.map(\.chatID) == [other.chatID])
    }
}
