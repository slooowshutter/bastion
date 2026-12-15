import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a4172_onlyTheMountedPageOwnsTheWorkCard() async throws {
    let box = A959States()
    let bench = try A2207Bench(box, hosts: a2207Own)
    let model = bench.model
    let test = try #require(bench.work.tests.first)
    let key = test.id
    try await bench.armed(key, box)
    let home = try #require(model.needsYou.shown[key])
    #expect(home.workPage == .overview)
    #expect(model.currentWorkCard(key, token: home.token))

    model.page = .needsYou
    #expect(!model.currentWorkCard(key, token: home.token))
    #expect(!model.needsYouArmed(key))
    try await bench.until("the full test card replaced its Overview row") {
        model.needsYou.shown[key]?.workPage == .needsYou && model.needsYou.seen[key]?.count == 2
    }
    let full = try #require(model.needsYou.shown[key])
    #expect(full.token != home.token)
    #expect(!model.needsYouArmed(key))
    model.noteNeedsYouShown(key, card: home.card, token: home.token, on: .overview)
    model.forgetNeedsYouShown(key, token: home.token)
    #expect(model.needsYou.shown[key] == full)

    model.page = .overview
    try await bench.until("the Overview row returned") {
        model.needsYou.shown[key]?.workPage == .overview && model.needsYou.seen[key]?.count == 2
    }
    let row = try #require(model.needsYou.shown[key])
    #expect(row.token != home.token && row.token != full.token)
    #expect(!model.needsYouArmed(key))
    try await bench.armed(key, box)
    let seen = model.needsYou.seen[key]
    model.noteNeedsYouShown(key, card: full.card, token: full.token, on: .needsYou)
    model.noteNeedsYouSeen(key, part: .buttons, frame: .zero, token: full.token)
    model.forgetNeedsYouShown(key, token: full.token)
    #expect(!model.currentWorkCard(key, token: full.token))
    #expect(!model.currentWorkCard(key, token: home.token))
    #expect(model.currentWorkCard(key, token: row.token))
    #expect(model.needsYou.seen[key] == seen)
    #expect(model.needsYouArmed(key))

    // The overlay can arrive before SwiftUI sends onDisappear to the row.
    model.artifacts = DashboardArtifacts(model)
    model.noteNeedsYouShown(key, card: home.card, token: home.token, on: .overview)
    #expect(model.needsYou.shown[key]?.token != home.token)
    #expect(!model.currentWorkCard(key, token: row.token))
    #expect(!bench.work.answer(test, .works))
    #expect(bench.work.sending.isEmpty)
}

@MainActor @Test func a4172_approvalKeepsTheOtherWorkRowsAndTheirVisibility() async throws {
    let box = A959States()
    let host = try await A929Host()
    defer { Task { await host.stop() } }
    let bench = try A2207Bench(box, connection: host.connection, hosts: { chips, states in
        var rows = a2207Own(chips, states)
        let ask = a959Chat("c-ask", "w-alpha", minutesAgo: 2)
        rows[0].work.chats = [ask]
        states.states[ask.chatID] = a959Asking(ask, said: "", [a959Request("req-a")])
        return rows
    })
    bench.window.connect(host.connection)
    let model = bench.model
    let item = try bench.item("c-ask")
    let test = try #require(bench.work.tests.first)
    let todo = try #require(bench.work.todos.first)
    try await bench.until("both work rows registered") {
        [test.id, todo.id].allSatisfy { model.needsYou.seen[$0]?.count == 2 }
    }
    try await bench.armed(try #require(item.frontKey), box)
    let drawn = try #require(model.needsYou.shown[test.id])
    let setup = try #require(model.needsYou.shown[todo.id])
    let seen = model.needsYou.seen[test.id]
    let place = model.needsYou.places[test.id]
    let visible = model.needsYou.inView.contains(test.id)
    #expect(model.perform(try bench.button(item, "Allow").action, for: item))
    #expect(model.needsYou.shown[test.id] == drawn)
    #expect(model.needsYou.shown[todo.id] == setup)
    #expect(model.needsYou.seen[test.id] == seen)
    #expect(model.needsYou.places[test.id] == place)
    #expect(model.needsYou.inView.contains(test.id) == visible)
    try await a35Until("only the approval was sent") { await a2207Sent(host) == ["c-ask req-a allowOnce"] }
    try await bench.armed(test.id, box)
    #expect(model.currentWorkCard(test.id, token: drawn.token))
    #expect(bench.work.sending.isEmpty)
}
