import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4446_keysFollowTheStateMenuOrderAndRequireFocus() {
    let states = PhoneAgentStateBar.states
    #expect(states.first == .some(nil))
    #expect(states.compactMap { $0 } == PhoneAgentState.allCases)
    let last = states.count - 1
    func next(_ key: KeyEquivalent, from index: Int? = 0, rtl: Bool = false, modifiers: EventModifiers = []) -> Int? {
        PhoneAgentStateBar.neighbor(of: index, key: key, modifiers: modifiers, rtl: rtl)
    }
    #expect(next(.leftArrow) == last)
    #expect(next(.rightArrow, rtl: true) == last)
    #expect(next(.leftArrow, from: last, rtl: true) == 0)
    #expect(next(.rightArrow) == 1)
    #expect(next(.downArrow, rtl: true) == 1)
    #expect(next(.upArrow) == last)
    #expect(next(.home, from: last) == 0)
    #expect(next(.end) == last)
    #expect(next(.end, from: nil) == nil)
    #expect(next(.rightArrow, from: states.count) == nil)
    #expect(next(.return) == nil)
    for modifier in [EventModifiers.command, .control, .option, .shift] {
        #expect(next(.downArrow, modifiers: modifier) == nil)
    }
}

#if os(macOS)
import AppKit

@MainActor @Test func a4446_selectFoldedFailureAndClearAnEmptyStateWithoutChangingScope() throws {
    let lead = PhoneDrawerChat(id: "root", title: "Lead", state: .idle, age: "")
    var child = PhoneDrawerChat(id: "child", title: "Review", state: .unread, age: "", parentID: lead.id)
    child.outcome = .with { $0.status = .failed }
    let row = PhoneDrawerRow(recordID: "mac", workspace: PhoneSample.chatWorkspace, projectID: "app",
                             chats: [lead, child], fromSyncedHost: false)
    let home = PhoneHomeValues.of(rows: [row], needsYou: 0, machines: [])
    var filter = PhoneAgentsFilter()
    func results() -> (groups: [PhoneAgentsFilter.Group], counts: PhoneAgentsFilter.StateCounts) {
        filter.results(rows: home.rows, projects: home.projects, page: .agents, organizations: home.organizations, models: [:])
    }
    let group = try #require(results().groups.first)
    filter.projectID = group.id
    filter.toggle(try #require(group.agents.first).id)
    let folded = results()
    #expect(folded.groups.first?.agents.map(\.chat.id) == [lead.id])
    let controls = PhoneAgentFilters(home: home, filter: Binding(get: { filter }, set: { filter = $0 }), counts: folded.counts)
    let (window, root) = PhoneSnapshot.laidOutView(of: controls.frame(width: 320), dynamicTypeSize: .large)
    defer { window.close() }
    let nodes = a3012Nodes(root)
    let failure = try #require(nodes.first { $0.id == "agents.state.failed" })
    #expect(failure.object.accessibilityLabel?() == "Failed · 1 · Last known")
    try #require(failure.press())
    #expect(filter.state == .failed && filter.folded.isEmpty)
    #expect(results().groups.first?.agents.map(\.chat.id) == [child.id])
    try #require(nodes.first { $0.id == "agents.state.needsYou" }?.press() == true)
    #expect(filter.state == .needsYou && results().groups.isEmpty)
    try #require(nodes.first { $0.id == "agents.state.all" }?.press() == true)
    #expect(filter.state == nil && filter.projectID == group.id)
    #expect(results().groups.first?.agents.count == 2 && home.needsYou == 0)
}

@MainActor @Test func a4446_narrowRTLAtLargeTextUsesOnlyTheMenuWhileSearching() {
    let home = PhoneHomeValues.of(rows: [], needsYou: 0, machines: [])
    var filter = PhoneAgentsFilter(state: .failed)
    for query in ["", "review", ""] {
        filter.query = query
        let controls = PhoneAgentFilters(home: home, filter: .constant(filter), counts: .init())
        let view = controls.frame(width: 284).environment(\.layoutDirection, .rightToLeft)
        let (window, root) = PhoneSnapshot.laidOutView(of: view, dynamicTypeSize: PhoneTheme.largestTextSize)
        defer { window.close() }
        let ids = a3012Nodes(root).compactMap(\.id)
        #expect(ids.contains("agents.state.failed") == query.isEmpty)
        #expect(ids.contains("agents.filters") == !query.isEmpty)
        #expect(controls.scope.contains("Failed"))
    }
}
#endif
