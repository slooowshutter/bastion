import SwiftUI
import Testing
#if os(macOS)
import AppKit
#endif
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private struct A4304Sample {
    let link = Connection(dialer: FixtureDialer(), credentials: Credentials(deviceID: BastionID.make(), token: "", build: "test"))
    var host: PhoneHost

    init() {
        var mac = NeedsYouChiefSample.host
        mac.record.firstHostID = "home"
        mac.host.epoch = 1
        var sample = phoneSnapshot(chatState: .running)
        sample.projects[0].kind = .git
        sample.workspaces[0].createdMs = 1
        sample.chats[0].agent = "claude"
        sample.chats[0].createdMs = 2
        var child = sample.chats[0]
        child.parentChatID = child.chatID
        child.chatID = "child"
        child.title = "Review"
        mac.work.projects = sample.projects
        mac.work.workspaces = sample.workspaces
        mac.work.agents = AgentSamples.agents
        mac.work.chats = sample.chats + [child]
        host = mac
    }

    func tree(_ filter: PhoneAgentsFilter = PhoneAgentsFilter(), other: PhoneHost? = nil)
        -> (keys: PhoneAgentsKeys, groups: [PhoneAgentsFilter.Group]) {
        let hosts = [host] + [other].compactMap { $0 }
        let rows = PhoneRoot.drawerRows(hosts: hosts, facts: [:], now: Date())
        let sources = hosts.map { PhoneDrawerGroups($0, machine: $0.id, connection: link) }
        let details = PhoneAgentDetails(home: .of(rows: rows, needsYou: 0, machines: []), hosts: hosts,
                                        sources: sources, generations: [:])
        let matches = filter.groups(rows: rows, projects: [], page: .agents)
        // The second Mac joins an open visit. A tie must not depend on drawer sorting.
        let initial = rows.filter { $0.recordID == host.id }
        let visible = filter.groups(rows: initial, projects: [], page: .agents)
        let visit = PhoneAgentsOrder().showing(visible, in: initial).order
        let groups = visit.showing(matches, in: rows).groups
        return (PhoneAgentsKeys(groups, filter: filter, details: details), groups)
    }
}

@MainActor @Test func a4304_onlyArrowsMoveBetweenVerifiedDetailsAndMirrorInRTL() throws {
    let (keys, groups) = A4304Sample().tree()
    let items = try #require(groups.first?.agents)
    let parent = try #require(items.first.flatMap(keys.agent)?.target)
    let child = try #require(items.last.flatMap(keys.agent)?.target)
    #expect(parent != child)
    #expect(keys.move(from: parent, key: .upArrow, modifiers: [], rtl: false) == .stay)
    #expect(keys.move(from: parent, key: .downArrow, modifiers: [.numericPad], rtl: false) == .focus(child))
    #expect(keys.move(from: child, key: .upArrow, modifiers: [], rtl: true) == .focus(parent))
    #expect(keys.move(from: child, key: .downArrow, modifiers: [], rtl: false) == .stay)
    for rtl in [true, false] {
        let forward: KeyEquivalent = rtl ? .leftArrow : .rightArrow
        let back: KeyEquivalent = rtl ? .rightArrow : .leftArrow
        #expect(keys.move(from: parent, key: forward, modifiers: [], rtl: rtl) == .focus(child))
        #expect(keys.move(from: child, key: back, modifiers: [], rtl: rtl) == .focus(parent))
        #expect(keys.move(from: parent, key: back, modifiers: [], rtl: rtl) == .toggle)
        for modifier: EventModifiers in [.shift, .command, .option, .control] {
            #expect(keys.move(from: parent, key: back, modifiers: modifier, rtl: rtl) == nil)
        }
    }
    #expect(keys.move(from: parent, key: .return, modifiers: [], rtl: false) == nil)
    #expect(keys.move(from: parent, key: .space, modifiers: [], rtl: false) == nil)
}

@MainActor @Test func a4304_retireHiddenChildrenAndKeepFilteredLinksOutOfTheArrowPath() throws {
    var sample = A4304Sample()
    for index in sample.host.work.chats.indices { sample.host.work.chats[index].state = .idle }
    var filter = PhoneAgentsFilter()
    let (folded, groups) = sample.tree()
    let lead = try #require(groups.first.flatMap { filter.visibleAgents($0.agents).first })
    let parent = try #require(folded.agent(lead)?.target)
    #expect(lead.spokenLevel == "Level 1, collapsed")
    #expect(folded.move(from: parent, key: .leftArrow, modifiers: [], rtl: true) == .toggle)
    #expect(folded.move(from: parent, key: .rightArrow, modifiers: [], rtl: false) == .toggle)
    filter.toggle(lead.id, initiallyFolded: lead.folded)
    let (open, expanded) = sample.tree(filter)
    let child = try #require(expanded.first?.agents.last.flatMap(open.agent)?.target)
    #expect(open.move(from: parent, key: .rightArrow, modifiers: [], rtl: false) == .focus(child))
    filter.toggle(lead.id)
    let closed = sample.tree(filter).keys
    #expect(!closed.contains(child))
    #expect(closed.move(from: child, key: .upArrow, modifiers: [], rtl: false) == nil)
    filter.query = "Review"
    let results = sample.tree(filter).keys
    #expect(results.contains(child) && !results.contains(parent))
    #expect(results.move(from: child, key: .leftArrow, modifiers: [], rtl: false) == .stay)
}

@MainActor @Test func a4304_skipAmbiguousRowsAcrossGroupsAndRejectRetiredSessions() throws {
    var sample = A4304Sample()
    var other = sample.host
    other.record.id = "office"
    other.record.firstHostID = "office"
    let (before, groups) = sample.tree()
    let items = try #require(groups.first?.agents)
    let parent = try #require(items.first.flatMap(before.agent)?.target)
    let child = try #require(items.last.flatMap(before.agent)?.target)
    sample.host.work.chats.append(sample.host.work.chats[1])
    let (keys, both) = sample.tree(other: other)
    let next = try #require(both.last?.agents.first.flatMap(keys.agent)?.target)
    #expect(next.id.recordID == other.id && next.id.chatID == parent.id.chatID)
    #expect(!keys.contains(child))
    #expect(keys.move(from: parent, key: .downArrow, modifiers: [], rtl: false) == .focus(next))
    #expect(keys.move(from: parent, key: .rightArrow, modifiers: [], rtl: false) == .stay)
    #expect(!sample.tree().keys.contains(next))
    sample.host.host.epoch = 2
    let stale = sample.tree().keys
    #expect(!stale.contains(parent))
    #expect(stale.move(from: parent, key: .leftArrow, modifiers: [], rtl: false) == nil)
}

#if os(macOS)
private struct A4304Tree: View {
    let keys: PhoneAgentsKeys
    let items: [PhoneAgentsTreeRow]
    let inspect: @MainActor (PhoneAgentDetails.Agent) -> Void
    let open: @MainActor (PhoneDrawerRow, String) -> Void
    @FocusState private var focused: PhoneAgentDetails.Target?

    var body: some View {
        VStack {
            PhoneAgentsTree(items: items, filter: .constant(PhoneAgentsFilter()), keyboard: (keys, $focused),
                            inspect: inspect, open: open)
        }
    }
}

@MainActor @Test func a4304_detailChatAndParentRemainSeparateInTheHiddenTree() throws {
    let (keys, groups) = A4304Sample().tree()
    let items = try #require(groups.first?.agents)
    let child = try #require(items.last.flatMap(keys.agent))
    var inspected: [PhoneAgentDetails.Target] = []
    var opened: [String] = []
    let view = A4304Tree(keys: keys, items: items, inspect: { inspected.append($0.target) },
                        open: { _, id in opened.append(id) })
    let (window, root) = PhoneSnapshot.laidOutView(of: view, dynamicTypeSize: .large)
    defer { window.close() }
    #expect(!window.isVisible)
    let nodes = a3012Nodes(root)
    let prefix = child.row.id + "."
    let parentButton = try #require(nodes.first { $0.id == "inspect.agent." + prefix + "chat-1" })
    let childButton = try #require(nodes.first { $0.id == "inspect.agent." + prefix + "child" })
    let level: String? = parentButton.object.accessibilityValue?() ?? nil
    let childLevel: String? = childButton.object.accessibilityValue?() ?? nil
    #expect(level == "Level 1, expanded" && childLevel == "Level 2")
    #expect(childButton.press())
    #expect(inspected == [child.target] && opened.isEmpty)
    #expect(nodes.first { $0.id == "agent." + prefix + "child" }?.press() == true)
    #expect(nodes.first { $0.id == "agent.parent." + prefix + "child" }?.press() == true)
    #expect(opened == ["child", "chat-1"] && inspected == [child.target])
    #expect(!window.isVisible)
}
#endif
