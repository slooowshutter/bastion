import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private final class A3812Reply {
    var count = 0
    var finish: (@MainActor (String?) -> Void)?

    func send(_ box: A959States, _ dock: FixtureDock, _ board: DashboardController,
              chat: String = "c-five", button: String = "Reject") async throws -> NeedsYouItem {
        let model = board.model
        model.isFixture = true
        model.refresh()
        model.needsYou.send = { [weak self] _, _, done in
            self?.count += 1
            self?.finish = done
        }
        let item = try await a959Front(dock, board, box, chat)
        try #require(model.destination(for: item.agent) != nil)
        try #require(model.perform(try a959Button(item, button).action, for: item))
        try #require(count == 1)
        return item
    }
}

@MainActor @Test(arguments: [true, false])
func a3812_middleQuestionWaitsForBothTheReplyAndRemovalWithoutArmingTheNext(_ streamFirst: Bool) async throws {
    let box = A959States()
    let bench = try A1712Bench(box)
    defer { bench.window.dock.window?.close() }
    let model = bench.model, reply = A3812Reply()
    let next = try a959Item(bench.dashboard, "c-ask")
    let nextKey = try #require(next.frontKey)
    let item = try await reply.send(box, bench.window, bench.dashboard)
    model.refresh()
    #expect(model.needsYou.picked == item.id)
    if streamFirst {
        a959Resolve(box, item.agent.id)
        model.refresh()
        try await bench.until("the original row left, the answer is not confirmed") {
            model.needsYou.picked != item.id
        }
        #expect(model.needsYou.picked != next.id)
        reply.finish?(nil)
    } else {
        reply.finish?(nil)
        model.refresh()
        #expect(model.needsYou.picked == item.id)
        a959Resolve(box, item.agent.id)
        model.refresh()
    }
    #expect(model.needsYou.picked == next.id)
    try await bench.until("the adjacent question is drawn") { model.needsYou.shown[nextKey] != nil }
    #expect(!model.needsYouArmed(nextKey))
    #expect(!model.perform(try a959Button(next, "Allow").action, for: next))
    #expect(reply.count == 1)
}

@MainActor @Test func a3812_lastQuestionTakesThePreviousRow() async throws {
    let box = A959States()
    let (window, board) = try a959Window(box) { chips, states in
        var hosts = a959Hosts(chips, states)
        hosts[0].work.chats.removeAll { $0.workspaceID == "w-move" }
        hosts[1].work.chats.removeAll()
        return hosts
    }
    defer { window.dock.window?.close() }
    let reply = A3812Reply()
    NeedsYouWork.register(NeedsYouWork(model: board.model, source: .none), for: board.model)
    let previous = try a959Item(board, "c-five")
    let item = try await reply.send(box, window, board, chat: "c-ask", button: "Deny")
    #expect(board.model.needsYouItems.last?.id == item.id)
    reply.finish?(nil)
    a959Resolve(box, item.agent.id)
    board.model.refresh()
    #expect(board.model.needsYou.picked == previous.id)
}

@MainActor @Test func a3812_theVisibleProjectOrderWinsOverTheUnfilteredOrder() async throws {
    let box = A959States()
    let bench = try A1712Bench(box)
    defer { bench.window.dock.window?.close() }
    let model = bench.model, reply = A3812Reply()
    var other = bench.hosts.hosts[0].work.projects[0]
    other.projectID = "p-other"
    bench.hosts.hosts[0].work.projects.append(other)
    let i = try #require(bench.hosts.hosts[0].work.workspaces.firstIndex { $0.workspaceID == "w-alpha" })
    bench.hosts.hosts[0].work.workspaces[i].projectID = other.projectID
    let project = AgentsProject.ID(hostID: bench.hosts.hosts[0].chip.id, projectID: "p-app")
    model.focusNeedsYouProject(project, work: bench.work)
    let expected = try a959Item(bench.dashboard, "c-move")
    let item = try await reply.send(box, bench.window, bench.dashboard)
    #expect(NeedsYouEntry.next(after: item.id, in: bench.entries) != expected.id)
    reply.finish?(nil)
    a959Resolve(box, item.agent.id)
    model.refresh()
    #expect(model.needsYou.picked == expected.id && model.needsYou.projectID == project)
}

@MainActor @Test(arguments: [true, false])
func a3812_ownerChoiceCancelsTheHandoffEvenWhenReselectingTheFallback(_ streamFirst: Bool) async throws {
    let box = A959States()
    let bench = try A1712Bench(box)
    defer { bench.window.dock.window?.close() }
    let model = bench.model, reply = A3812Reply()
    let item = try await reply.send(box, bench.window, bench.dashboard)
    let owner = try a959Item(bench.dashboard, streamFirst ? "c-engine" : "c-wait")
    if streamFirst {
        a959Resolve(box, item.agent.id)
        model.refresh()
        try await bench.until("ordinary fallback") { model.needsYou.picked == owner.id }
    }
    model.pickNeedsYou(owner.id)
    reply.finish?(nil)
    if !streamFirst { a959Resolve(box, item.agent.id) }
    model.refresh()
    #expect(model.needsYou.picked == owner.id)
    #expect(reply.count == 1)
}

@MainActor @Test(arguments: ["failure", "changed", "covered", "expired"])
func a3812_failureOrReplacementCannotAdvanceOnALaterDisappearance(_ scenario: String) async throws {
    let box = A959States()
    let bench = try A1712Bench(box)
    defer { bench.window.dock.window?.close() }
    let model = bench.model, reply = A3812Reply()
    let item = try await reply.send(box, bench.window, bench.dashboard)
    reply.finish?(scenario == "failure" ? "Not accepted" : nil)
    if scenario == "changed" {
        box.states[item.agent.id]?.approvals = [.init(itemID: "tool-different", request: a959Request("different"))]
        model.refresh()
    } else if scenario == "covered" {
        let layer = NSView(frame: bench.window.root.bounds)
        // This offscreen overlay has no click or resize event to trigger a cover check.
        bench.window.root.addSubview(layer)
        model.needsYou.cover.look()
        try await bench.until("the overlay covers the page") { model.needsYou.cover.covered }
        layer.removeFromSuperview()
        model.needsYou.cover.look()
        try await bench.until("the overlay is gone") { !model.needsYou.cover.covered }
    } else if scenario == "expired" {
        box.advance(NeedsYouModel.sendingHold + 1)
    }
    #expect(model.needsYou.picked == item.id)
    a959Resolve(box, item.agent.id)
    model.refresh()
    try await bench.until("ordinary refresh chooses the first visible item") {
        model.needsYou.picked == model.needsYouItems.first?.id
    }
    #expect(reply.count == 1)
}
