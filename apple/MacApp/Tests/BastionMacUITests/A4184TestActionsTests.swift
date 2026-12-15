import AppKit
import BastionKit
import SwiftUI
import Testing
@testable import BastionMacUI

@MainActor private func a4184Actions(_ test: NeedsYouTest, _ model: DashboardModel, _ work: NeedsYouWork) throws -> NeedsYouTestActions {
    let token = try #require(model.needsYou.shown[test.id]?.token)
    return NeedsYouTestActions(model: model, work: work, test: test, token: token)
}

@MainActor @Test func a4184_testLinksAndServerStartsRetireWithTheirOwnCard() async throws {
    let box = A959States()
    let bench = try A1712Bench(box)
    let model = bench.model
    let work = bench.work
    let gamma = try #require(work.tests.first { $0.workspaceID == "w-gamma" })
    let pricing = try #require(work.tests.first { $0.item.id == "pricing" })
    try await bench.front(gamma.id, box)
    let oldStart = try a4184Actions(gamma, model, work).open
    model.pickNeedsYou(pricing.id)
    oldStart()
    #expect(work.starting.isEmpty)
    try await bench.front(pricing.id, box)
    let address = try a4184Actions(pricing, model, work).open
    address()
    #expect(bench.spy.opened == ["https://preview.example.com/pricing"])
    try await bench.front(gamma.id, box)
    address()
    oldStart()
    #expect(work.starting.isEmpty && bench.spy.opened.count == 1)
    let start = try a4184Actions(gamma, model, work).open
    start()
    try await bench.until("only Gamma's current start ran") {
        bench.spy.started == ["w-gamma"] && work.starting.isEmpty
    }
    model.page = .overview
    start()
    #expect(work.starting.isEmpty && bench.spy.started == ["w-gamma"])
}

@MainActor @Test func a4184_overviewRechecksThePortEvenWhenTheTestWordsNeverChange() async throws {
    let box = A959States()
    @MainActor final class Ports { var listening = false }
    let ports = Ports()
    let bench = try A2207Bench(box, hosts: a2207Own, ports: { ports.listening ? a2207Ports($0) : [] })
    let model = bench.model
    let work = bench.work
    let test = try #require(work.tests.first)
    try await bench.drawn(test.id)
    #expect(test.link == .start(path: "/signup"))
    let start = try a4184Actions(test, model, work).open
    ports.listening = true
    start()
    let updated = try #require(work.tests.first)
    #expect(updated.link == .page(path: "/signup", port: 4100))
    #expect(work.starting.isEmpty && bench.spy.started.isEmpty)
    let open = try a4184Actions(updated, model, work).open
    open()
    try await bench.until("the current forwarded page opens") { bench.spy.opened == ["w-alpha 4100/signup"] }
    model.page = .needsYou
    open()
    try await bench.until("the full card replaces Overview") { model.needsYou.shown[test.id]?.workPage == .needsYou }
    open()
    #expect(bench.spy.opened == ["w-alpha 4100/signup"] && bench.spy.started.isEmpty)
}

@MainActor @Test func a4184_aRetiredEditorAndEscapeCannotChangeOrClearTheCurrentNote() async throws {
    let box = A959States()
    let bench = try A1712Bench(box)
    let model = bench.model
    let work = bench.work
    let test = try #require(work.tests.first { $0.item.id == "signup" })
    let other = try #require(work.tests.first { $0.item.id == "pricing" })
    try await bench.front(test.id, box)
    let old = try a4184Actions(test, model, work)
    old.openNote()
    let text = old.text
    text.wrappedValue = "The form is empty."
    #expect(work.notes[test.id] == "The form is empty.")
    bench.hosts.change(test.workspaceID) { $0.tests[0].title = "Try the new form" }
    work.refresh()
    let replacement = try #require(work.tests.first { $0.id == test.id })
    try await bench.until("the replacement card arrived") {
        model.needsYou.shown[test.id]?.card == .test(replacement.card)
    }
    #expect(replacement.card != test.card)
    let current = try a4184Actions(replacement, model, work)
    current.text.wrappedValue = "Keep this note."
    text.wrappedValue = "Old text"
    #expect(!old.cancelNote())
    #expect(work.notes[test.id] == "Keep this note.")
    try await bench.front(other.id, box)
    try await bench.front(test.id, box)
    let returned = try a4184Actions(replacement, model, work)
    current.text.wrappedValue = "Retired editor"
    #expect(!current.cancelNote())
    #expect(work.notes[test.id] == "Keep this note.")
    #expect(returned.cancelNote())
    current.openNote()
    text.wrappedValue = "A closed note stays closed."
    #expect(work.notes[test.id] == nil)
    #expect(work.sending.isEmpty && bench.spy.started.isEmpty && bench.spy.opened.isEmpty)
}
