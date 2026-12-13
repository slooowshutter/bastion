import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

@MainActor private func hosts58(_ chips: [HostChip], _ box: A959States) -> [WorkHost] {
    var work = WorkState()
    var project = BNProject()
    project.projectID = "p-app"
    project.name = "App"
    project.kind = .git
    work.projects = [project]
    work.workspaces = [a959Workspace("one", "One")]
    for id in ["first", "other", "third"] {
        let two = id == "first"
        var chat = a959Chat(id, "one", minutesAgo: two ? 9 : 5, approvals: two ? 2 : 1)
        if !two { chat.agent = "codex" }
        work.chats.append(chat)
        let request = a959Request(id, input: #"{"command":"make test"}"#)
        let next = a959Request("second", input: #"{"command":"make release"}"#)
        box.states[id] = a959Asking(chat, said: "", two ? [request, next] : [request])
    }
    return [WorkHost(chip: chips[0], work: work)]
}

@MainActor @Test func a3558_aRapidSecondClickCannotPushTheNextAnswerBelowTheFold() async throws {
    let box = A959States()
    let (window, dashboard) = try a959Window(box, hosts: hosts58)
    let host = try await A929Host()
    window.connect(host.connection)
    let model = dashboard.model
    let needs = model.needsYou
    do {
        let first = try await a959Front(window, dashboard, box, "first")
        let key = try #require(first.frontKey)
        let before = try #require(needs.watched[key])
        try #require(model.perform(try a959Button(first, "Allow").action, for: first))
        #expect(!model.perform(try a959Button(first, "Allow").action, for: first))
        box.states["first"]?.approvals.removeFirst()
        model.refresh()
        let next = try a959Item(dashboard, "first")
        let second = try #require(next.frontKey)
        try await waitUntil("both parts of the next request", seconds: 30) {
            window.root.layoutSubtreeIfNeeded()
            return needs.shownSince[second] != nil
        }
        #expect(!model.perform(try a959Button(next, "Allow").action, for: next))
        try await a35Until("the original answer") { await a959Answers(host).count == 1 }
        try await waitUntil("second request drawn", seconds: 30) {
            window.root.layoutSubtreeIfNeeded()
            return needs.watched[second] != nil && needs.seen[second]?.count == 2
        }
        let after = try #require(needs.watched[second])
        #expect(needs.refusal?.key == second)
        #expect(after.height == before.height)
        #expect(!model.needsYouArmed(second))
        #expect(needs.inView.contains(second))
        box.advance(NeedsYouModel.armDelay)
        #expect(model.needsYouArmed(second))
        #expect(model.needsYouDone.count == 1)
    } catch {
        await host.stop()
        throw error
    }
    await host.stop()
}
