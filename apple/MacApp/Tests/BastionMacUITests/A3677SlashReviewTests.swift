import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

private func reported77(_ branch: String, request: UInt32? = nil) -> BNGitState {
    var git = BNGitState()
    git.branch = branch
    git.ahead = 1
    if let request {
        git.pullRequest.number = request
        git.pullRequest.state = .open
        git.pullRequest.url = "https://github.com/fitfight/fitfight/pull/\(request)"
    }
    return git
}

@MainActor @Test func a3677_theHeaderOnlyOffersAnActionFromAVerifiedReport() {
    func offered(_ git: BNGitState?) -> ComposerSlash.ReviewCommand? {
        ChatPageReview(visit: UUID(), connection: nil, git: git, diff: nil).command
    }
    #expect(offered(nil) == nil)
    var git = reported77("branch")
    #expect(offered(git) == .draft)
    git.ahead = 0
    #expect(offered(git) == nil)
    git.uncommitted = 1
    #expect(offered(git) == .draft)
    git.fetchError = "Offline"
    #expect(offered(git) == nil)
    git = reported77("branch", request: 42)
    #expect(offered(git) != nil)
    git.pullRequest.number = 43
    #expect(offered(git) == nil)
    git.pullRequest.number = 42
    git.prError = "Refreshing"
    #expect(offered(git) == nil)
    git.prError = ""
    git.pullRequest.state = .closed
    #expect(offered(git) == nil)
}

@MainActor @Test func a3677_theKeyboardCannotActOnThePreviousPullRequest() async throws {
    try await withA35 { bench in
        let chat = bench.chat
        chat.fileReview = bench.review
        bench.review.reviewChat = chat
        let selected = try #require(chat.selection())
        let id = try #require(chat.shown)
        var record = try #require(chat.record(of: id))
        record.state = .idle
        record.pendingApprovals = 0
        record.queued = 0
        record.lastSeq = 0
        a35ChangeWork(bench) { work in
            work.chats.removeAll { $0.chatID == id.chatID }
            work.chats.append(record)
        }
        try await a35Until("the session and Git reports are watched") {
            let streams = await bench.host.subscribed
            return streams.contains("session:" + id.chatID) && streams.contains("git:" + id.workspaceID)
        }
        chat.sampleState = { _ in nil }
        await bench.host.resetSession(record)
        @MainActor func show(_ state: BNGitState) async throws {
            await bench.host.sendGit(state, of: id.workspaceID)
            try await a35Until("the current report") {
                bench.review.git == state && chat.frontSlot?.model?.state.sessionState == .idle
            }
            chat.render()
            bench.layout()
        }
        let branch = selected.workspace.branch
        try await show(reported77(branch, request: 42))
        let pane = try #require(chat.frontSlot)
        let box = pane.pane.composer
        let text = try #require(find(box, ComposerID.text) as? NSTextView)
        let window = try #require(text.window)
        try #require(window.makeFirstResponder(text))
        var opened = [DrawerKind]()
        bench.review.openDrawer = { opened.append($0) }
        text.insertText("/pr", replacementRange: NSRange(location: 0, length: text.string.utf16.count))
        let menu = try #require(box.slashMenu)
        let target = try #require(chat.slashTarget(pane, text: "/pr"))
        try #require(target.items.first?.enabled == true)
        try await show(reported77(branch, request: 43))
        menu.onPick?(0)
        chat.chooseSlash(.pr, target: target, text: "/pr", slot: pane)
        #expect(opened.isEmpty)
        #expect(box.model.draft == "/pr")
        try await show(reported77(branch))
        let draft = try #require(chat.slashTarget(pane, text: "/pr"))
        try #require(draft.items.first?.enabled == true)
        try #require(window.makeFirstResponder(text))
        chat.chooseSlash(.pr, target: draft, text: "/pr", slot: pane)
        let base = selected.project?.settings.baseBranch ?? ""
        #expect(box.model.draft == WorkspaceAction.createPullRequest.prompt(base: base.isEmpty ? "main" : base, number: 0))
        #expect(opened.isEmpty)
    }
}
