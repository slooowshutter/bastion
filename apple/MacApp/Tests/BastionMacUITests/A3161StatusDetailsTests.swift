import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor @Test func a3161_stageAndEditorFollowWorkspaceProgressAndSettings() throws {
    var state = AppStatusState()
    var actions = AppStatusActions.none
    var clicks = 0
    actions.openTabSize = { clicks += 1 }
    func item(_ id: StatusBarItem.ID) -> StatusBarItem? {
        AppStatusWords.items(state, actions: actions).first { $0.id == id }
    }
    #expect(item(.stage) == nil)
    #expect(item(.indent) == nil)
    var progress = BNWorkspaceProgress()
    progress.stage = .inReview
    progress.next = "next: test the sign-in flow"
    state.stage = progress
    let stage = try #require(item(.stage))
    #expect(stage.text == "In review")
    #expect(stage.detail == progress.next && stage.tooltip.contains(progress.next))
    state.stage?.stage = .unspecified
    #expect(item(.stage) == nil)
    state.tabSize = 4
    let click = try #require(item(.indent)?.click)
    click(NSView())
    #expect(clicks == 1 && item(.indent)?.text == "Spaces: 4")
    state.tabSize = 2
    #expect(item(.indent)?.text == "Spaces: 2")
}

@MainActor @Test func a3161_retryPrefersTheForegroundAndRevertsToAnotherHostOnRecovery() throws {
    func host(_ id: String) -> WorkHost {
        var workspace = BNWorkspace()
        workspace.workspaceID = id + "-work"
        workspace.name = id
        workspace.state = .ready
        var chat = BNChat()
        chat.chatID = id + "-chat"
        chat.workspaceID = workspace.workspaceID
        chat.retry.attempt = 3
        chat.retry.maxRetries = 10
        chat.retry.errorStatus = 529
        chat.retry.retryDelayMs = 8000
        var work = WorkState()
        work.workspaces = [workspace]
        work.chats = [chat]
        return WorkHost(chip: HostChip(id: id, name: id, shortName: id, colorHex: "#4ade80"), work: work)
    }
    let home = host("home")
    let away = host("away")
    let front = ShownChat(hostID: "away", workspaceID: "away-work", chatID: "away-chat")
    var held = ChatState()
    held.chat = try #require(away.work.chats.first)
    held.retry = ChatRetry(.init(retry: held.chat.retry, tsMs: 1000))
    func read(_ hosts: [WorkHost]) -> StatusRetry? {
        StatusRetry.current(hosts: hosts, front: front, now: Date(timeIntervalSince1970: 2)) { id, hostID in
            id == front.chatID && hostID == front.hostID ? held : nil
        }
    }
    var actions = AppStatusActions.none
    var opened: ShownChat?
    actions.showRetry = { opened = $0 }
    let state = AppStatusState(retry: read([home, away]))
    let item = try #require(AppStatusWords.items(state, actions: actions).first { $0.id == .retry })
    #expect(item.text == "Retrying 3 of 10" && item.tone == .warn)
    #expect(item.detail == "Anthropic is overloaded" && item.tooltip.contains("next try in 7 s"))
    item.click?(NSView())
    #expect(opened == front)
    held.retry = nil
    #expect(read([home, away])?.chat.hostID == "home")
    #expect(read([away]) == nil)
    var archived = home
    archived.work.workspaces[0].state = .archived
    #expect(read([archived]) == nil)
}
