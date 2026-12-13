import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor
private func a3112Queue() -> NeedsYouValues {
    var values = NeedsYouChiefSample.values()
    values.manyMachines = true
    values.tests = [
        NeedsYouTest(
            recordID: "other", workspaceID: "charts", itemID: "chart", title: "Test the charts", workspace: "Admin",
            project: "Bastion", link: .devServer("/charts"), steps: ["Sign in"], expect: "Charts load.", machine: .home,
            progressMs: NeedsYouFixture.updatedMs, sending: .works)
    ]
    values.setups = [
        NeedsYouSetup(
            recordID: "other", workspaceID: "login", workspace: "Login", project: "Bastion", cause: "Setup failed", age: "2m", machine: .home)
    ]
    return values
}

@MainActor
@Test func a3112_eachKindCountsChiefOnceAndKeepsGroupOrder() {
    let values = a3112Queue()
    let all = NeedsYouFilter().apply(to: values)
    #expect(all.visible == values)
    #expect(all.counts == [.all: 6, .decide: 3, .test: 2, .do: 1])

    let decide = NeedsYouFilter(kind: .decide).apply(to: values)
    #expect(decide.visible.chief.map(\.item.kind) == [.question, .result])
    #expect(decide.visible.asks == values.asks)
    #expect(decide.visible.tests.isEmpty && decide.visible.setups.isEmpty)
    #expect(decide.counts == all.counts)

    let test = NeedsYouFilter(kind: .test).apply(to: values).visible
    #expect(test.chief.map(\.item.kind) == [.test])
    #expect(test.tests == values.tests)
    #expect(test.asks.isEmpty && test.setups.isEmpty)

    let work = NeedsYouFilter(kind: .do).apply(to: values).visible
    #expect(work.setups == values.setups)
    #expect(work.chief.isEmpty && work.asks.isEmpty && work.tests.isEmpty)
}

@MainActor
@Test func a3112_sameNamesAndItemIDsStayOnTheirOwnMac() throws {
    var values = a3112Queue()
    values.stale = true
    var copy = try #require(values.tests.first)
    copy.recordID = NeedsYouChiefSample.recordID
    copy.sending = nil
    copy.failure = "Offline"
    values.tests.insert(copy, at: 0)
    let selected = NeedsYouFilter(kind: .test, recordID: "other").apply(to: values)
    #expect(selected.machines.map(\.id) == ["other", NeedsYouChiefSample.recordID])
    #expect(Set(selected.machines.map(\.label)).count == 2)
    #expect(selected.counts == [.all: 2, .test: 1, .do: 1])
    #expect(selected.visible.chief.isEmpty && selected.visible.setups.isEmpty)
    #expect(selected.visible.stale)
    #expect(selected.visible.tests.map(\.key) == [NeedsYouAnswerKey(recordID: "other", workspaceID: "charts", itemID: "chart")])
    #expect(selected.visible.tests.first?.sending == .works)

    let home = NeedsYouFilter(kind: .test, recordID: copy.recordID).apply(to: values)
    #expect(home.visible.tests == [copy])
    #expect(home.visible.chief.first?.opensWorkspace == true)
    #expect(home.visible.chief.first?.opensPlan == true)
    #expect(home.counts == [.all: 5, .decide: 3, .test: 2])
    #expect(values.count == 4)
    let dashboard = PhoneHomeValues.of(rows: PhoneDrawerSample.rows, needsYou: values, machines: [])
    #expect(dashboard.needsYou == values.count && dashboard.waiting?.total == 7)
}

@MainActor
@Test func a3112_disappearingItemsDoNotSwitchMacOrRetargetAnAnswer() throws {
    let original = NeedsYouChiefSample.values()
    let test = try #require(original.chief.first { $0.item.kind == .test })
    let filter = NeedsYouFilter(kind: .test, recordID: test.recordID)
    var answers = NeedsYouAnswerState()
    answers.chiefSending[test.key] = NeedsYouChiefSent(chief: test, choiceID: NeedsYouChiefWords.works)
    var values = a3112Queue()
    values.chief = NeedsYouValues.of(hosts: [], facts: [:], answers: answers, now: NeedsYouChiefSample.now).chief
    let pinned = filter.apply(to: values)
    #expect(pinned.visible.chief.map(\.key) == [test.key])
    #expect(pinned.visible.chief.first?.sending == NeedsYouChiefWords.works)
    #expect(pinned.visible.tests.isEmpty)

    values.chief.removeAll()
    let noTests = filter.apply(to: values)
    #expect(noTests.visible.isEmpty && !values.isEmpty)
    #expect(noTests.counts == [.all: 1, .decide: 1])
    values.asks.removeAll()
    let noMac = filter.apply(to: values)
    #expect(noMac.visible.isEmpty && noMac.counts.isEmpty)
    #expect(noMac.machines.map(\.id) == ["other"])
    #expect(filter.isActive)
    #expect(NeedsYouFilter().apply(to: values).visible == values)
}

#if os(macOS)
import AppKit

@MainActor
@Test func a3112_filterTapsKeepTheOriginalAnswerAndResetAnEmptyQueue() throws {
    let values = NeedsYouChiefSample.values()
    var answers: [NeedsYouChiefKey] = []
    let actions = NeedsYouActions(
        openChat: { _ in }, openSetup: { _ in }, answer: { _, _, _ in },
        answerChief: { item, choice, _ in
            #expect(choice == NeedsYouChiefWords.works)
            answers.append(item.key)
        })
    let screen = NeedsYouScreen(values: values, actions: actions)
    let (window, view) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: .large)
    defer { withExtendedLifetime(window) {} }

    func press(_ id: String) throws {
        let button = try #require(a3012Nodes(view).first { $0.id == id })
        #expect(button.press())
        view.layoutSubtreeIfNeeded()
    }

    try press("needsYou.filter.do")
    #expect(a3012Nodes(view).contains { $0.id == "needsYou.filteredEmpty" })
    try press("needsYou.filter.test")
    let test = try #require(values.chief.first { $0.item.kind == .test })
    try press("needsYou.chief.\(test.recordID).\(test.item.itemID).works")
    #expect(answers == [test.key])
    try press("needsYou.filter.reset")
    #expect(a3012Nodes(view).contains { $0.id == "needsYou.chief.\(test.recordID).\(ChiefSamples.questionItemID).title" })
}

@MainActor
@Test func a3112_machineAndKindFiltersAtBothTextSizes() throws {
    let screen = NeedsYouScreen(values: a3112Queue()).environment(\.phoneDrawerMenu, {})
    let regular = try PhoneSnapshot.png(drawing: screen)
    let large = try PhoneSnapshot.png(drawing: screen, dynamicTypeSize: PhoneTheme.largestTextSize)
    #expect(!regular.isEmpty && !large.isEmpty && regular != large)
    if let folder = ProcessInfo.processInfo.environment["A3112_SHOTS"], !folder.isEmpty {
        let path = URL(fileURLWithPath: folder, isDirectory: true)
        try regular.write(to: path.appendingPathComponent("filters.png"))
        try large.write(to: path.appendingPathComponent("filters-large.png"))
    }
}
#endif
