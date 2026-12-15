import AppKit
import BastionKit
import SwiftUI
import Testing

@testable import BastionMacUI

private func a3619Review(_ branch: String) -> ReviewSample {
    var sample = ReviewSample()
    sample.git.branch = branch
    sample.git.linesAdded = 7
    sample.git.linesRemoved = 2
    sample.diff.added = 7
    sample.diff.removed = 2
    sample.diff.files = [.with { $0.path = "one.swift" }, .with { $0.path = "two.swift" }]
    sample.git.pullRequest.state = .open
    sample.git.pullRequest.number = 12
    sample.git.pullRequest.checksPassed = 3
    sample.git.pullRequest.checksPending = 1
    sample.git.pullRequest.checksFailed = 1
    return sample
}

@MainActor @Test func a3619_onlyVerifiedCountsReachThePropertyLabels() throws {
    var sample = a3619Review("next")
    func facts() -> ChatPageReview {
        ChatPageReview(visit: UUID(), connection: nil, git: sample.git, diff: sample.diff)
    }
    #expect(facts().changes == "+7 −2 in 2 files")
    #expect(facts().checks == "3 of 5 passed" && facts().pending)
    sample.git.pullRequest.checksPending = 0
    sample.git.pullRequest.checksFailed = 2
    #expect(!facts().pending && facts().checks == "3 of 5 passed")
    sample.git.pullRequest.checksFailed = UInt32.max
    #expect(facts().checks == nil)
    sample.git.pullRequest.checksFailed = 0
    sample.git.prError = "Offline"
    #expect(facts().checks == nil)
    sample.diff.added = 1
    #expect(facts().changes == "+7 −2")
    sample.diff.cut = true
    sample.git.clearLinesRemoved()
    #expect(facts().changes == nil)
    sample.git.uncommitted = 30
    sample.diff.cut = false
    sample.diff.skipped = [.init()]
    #expect(facts().changes == nil)
}

@MainActor @Test func a3619_verifiedDrawersOpenAndOldActionsCannotFollowANewSelection() throws {
    let name = "a3619." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let scene = try FixtureDock.chat(defaults: defaults)
    let selected = try #require(scene.review.selection())
    let slot = try #require(scene.chat.frontSlot)
    let pane = slot.pane
    scene.review.sample = a3619Review(selected.workspace.branch)
    scene.review.forget()
    scene.chat.fileReview = scene.review
    scene.review.reviewChat = scene.chat
    let settings = AppearanceSettings(defaults: defaults)
    pane.list.appearanceSettings = settings
    let before = pane.composer.model.draft
    var actions = [DrawerKind]()
    scene.review.openDrawer = { actions.append($0) }
    func layout() {
        scene.root.layoutSubtreeIfNeeded()
        pane.layoutSubtreeIfNeeded()
    }
    scene.refresh()
    layout()
    #expect(find(pane, "chat.page") == nil)
    settings.layout = .notion
    layout()
    let heading = try #require(find(pane, "chat.page") as? NSHostingView<ChatPageHeading>)
    let folded = heading.frame.height
    #expect(heading.rootView.page.chat == slot.chat)
    #expect(heading.rootView.page.review?.checks == "3 of 5 passed")
    #expect(heading.rootView.page.title == scene.chat.record(of: slot.chat)?.title)
    #expect(heading.rootView.page.face == ProjectFace.of(selected.project))
    heading.rootView.toggle()
    layout()
    #expect(heading.frame.height > folded && heading.frame.maxY <= pane.list.frame.minY)
    let active = heading.rootView
    active.open(.changes)
    active.open(.checks)
    #expect(actions == [.changes, .checks])
    Attachment.record(try Snapshotter.png(of: heading, size: heading.frame.size), named: "a3619-chat.png")
    var another = selected
    another.workspace.workspaceID = "elsewhere"
    scene.review.selection = { [another] in another }
    active.open(.checks)
    scene.review.selection = { selected }
    scene.chat.isReady = { _ in false }
    active.open(.changes)
    scene.refresh()
    layout()
    #expect(find(pane, "chat.page") == nil)
    #expect(actions == [.changes, .checks])
    scene.chat.isReady = { _ in true }
    scene.refresh()
    layout()
    settings.layout = .classic
    layout()
    active.open(.checks)
    #expect(find(pane, "chat.page") == nil)
    #expect(actions == [.changes, .checks] && pane.composer.model.draft == before)
}

@MainActor @Test func a3619_aShortChatGivesTheSpaceBackToTheListAndComposer() throws {
    let pane = ChatPaneView()
    let page = ChatPageSummary(chat: .init(hostID: "mac", workspaceID: "work", chatID: "one"),
                               projectID: "project", face: nil, title: "Review all the proposed changes to this project",
                               stage: "In progress", agent: "Working", review: nil)
    let size = NSSize(width: 336, height: 480)
    let window = host(pane, size: size)
    defer { window.orderOut(nil) }
    pane.setPage(page)
    pane.layoutSubtreeIfNeeded()
    let heading = try #require(find(pane, "chat.page") as? NSHostingView<ChatPageHeading>)
    #expect(!heading.isHidden && heading.frame.maxX <= pane.bounds.maxX)
    heading.rootView.toggle()
    pane.layoutSubtreeIfNeeded()
    #expect(heading.frame.maxY <= pane.list.frame.minY)
    pane.frame.size.height = pane.composer.preferredHeight + Theme.Chat.approvalButtonHeight
    pane.layoutSubtreeIfNeeded()
    #expect(heading.isHidden)
    #expect(pane.list.frame.height > 0 && pane.list.frame.maxY <= pane.composer.frame.minY)
}
