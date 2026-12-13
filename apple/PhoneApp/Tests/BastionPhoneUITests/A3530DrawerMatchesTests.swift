import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3530_prefixesKeepTheOriginalSpellingAndNeverInterpretHostTextAsLinks() throws {
    let text = "👩‍💻 Approve PR #214 · CaFe\u{301}-plan · Café [PR](https://example.test)"
    let terms = try #require(PhoneDrawerSearchTerms("pr café ca 214"))
    #expect(terms.matches(text))
    let prefixes = terms.prefixes(in: text).map { String(text[$0]) }
    #expect(prefixes == ["PR", "214", "CaFe\u{301}", "Café", "PR"])
    let marked = PhoneDrawerMatch.highlighted(text, matching: terms)
    #expect(String(marked.characters) == text)
    #expect(marked.runs.allSatisfy { $0.link == nil })
    let colored = marked.runs.filter { $0.foregroundColor == PhoneTheme.Color.accent }
    #expect(colored.map { String(marked.characters[$0.range]) } == prefixes)
    #expect(PhoneDrawerSearchTerms("pr")?.prefixes(in: "Approve").isEmpty == true)
}

@MainActor @Test func a3530_workspacesShareTheAllowanceAcrossHeadingsAndChatsKeepTheirHost() throws {
    var values = PhoneDrawerSample.values
    let actions = PhoneDrawerActions()
    let ordinary = PhoneDrawerSearchResults(query: "", values: values, actions: actions, grouping: .status)
        .displaying(expanded: [], mergedExpanded: false)
    #expect(ordinary.overflow.isEmpty)
    #expect(ordinary.pinned.count + ordinary.statuses.flatMap(\.rows).count == values.rows.count)

    let all = PhoneDrawerSearchResults(query: "bern", values: values, actions: actions, grouping: .status)
    let original = all.pinned + all.statuses.flatMap(\.rows)
    let page = all.displaying(expanded: [], mergedExpanded: true)
    #expect(page.overflow == [.workspaces])
    #expect((page.pinned + page.statuses.flatMap(\.rows)).map(\.id) == Array(original.prefix(4)).map(\.id))
    let more = all.displaying(expanded: [.workspaces], mergedExpanded: true)
    #expect(more.overflow.isEmpty)
    #expect(more.pinned + more.statuses.flatMap(\.rows) == original)
    let stages = PhoneDrawerSearchResults(query: "bern", values: values, actions: actions, grouping: .stages)
    let first = stages.displaying(expanded: [], mergedExpanded: true)
    #expect(first.stages.flatMap(\.rows).count == 4)
    #expect(first.overflow.contains(.workspaces))

    let source = try #require(values.rows.first { $0.chats.count > 1 })
    values.rows = (0..<6).map { index in
        var copy = source
        copy.recordID = "mac-\(index)"
        return copy
    }
    let matches = PhoneDrawerSearchResults(query: "badge cop", values: values, actions: actions, grouping: .status)
    let partial = matches.displaying(expanded: [.chats], mergedExpanded: true)
    #expect(partial.overflow == [.workspaces])
    #expect(Set(partial.chats.map(\.id)).count == 6)
    #expect(matches.displaying(expanded: [], mergedExpanded: true).chats.count == 4)
}

@MainActor @Test func a3530_moreActionsKeepReturnOnTheSameLiveProject() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    let host = PhoneTestHost()
    var snapshot = phoneSnapshot()
    let project = try #require(snapshot.projects.first)
    snapshot.projects = (0..<6).map { index in
        var row = project
        row.kind = .git
        row.name = "Project \(index)"
        if index != 0 { row.projectID = "extra-\(index)" }
        return row
    }
    await host.set(snapshot: snapshot)
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    let model = phoneModel(folder, host: host, keys: keys)
    model.start()
    await phoneEventually("paired drawer") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    var opened: [String] = []
    let actions = PhoneDrawerActions(canOpenPlaces: { true }, searchActions: PhoneDrawerActionSearch(
        model: model, talkReady: { false }, start: { opened.append($0.id.projectID) }))
    let values = PhoneDrawerValues(groupHosts: PhoneDrawerGroups.live(model))
    let all = PhoneDrawerSearchResults(query: "new work", values: values, actions: actions, grouping: .status)
    let page = all.displaying(expanded: [], mergedExpanded: true)
    #expect(page.overflow == [.actions])
    #expect(page.commands.count == 5)
    let first = try #require(page.first(mergedExpanded: true))
    let expanded = all.displaying(expanded: [.actions], mergedExpanded: true)
    #expect(expanded.commands.count == 6 && expanded.overflow.isEmpty && opened.isEmpty)
    let current = expanded.first(mergedExpanded: true)
    #expect(first.matches(current))
    first.submit(current: current, query: all.term, term: all.term, actions: actions) {}
    #expect(opened == [project.projectID])
    await model.stop()
    first.submit(current: current, query: all.term, term: all.term, actions: actions) {}
    #expect(opened == [project.projectID])
}

#if os(macOS)
@MainActor @Test func a3530_markedRowStaysOneAccessibleButtonAtLargeSize() throws {
    let place = PhoneDrawerSearchPlace(id: .settings, title: "Settings", symbol: "gearshape", detail: "Accounts, voice, notifications")
    var opened = false
    let row = PhoneDrawerSearchRow(place: place, marked: true) { opened = true }
    let content = row.environment(\.phoneDrawerTerms, PhoneDrawerSearchTerms("se acc")).frame(width: 280)
    let (window, view) = PhoneSnapshot.laidOutView(of: content, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    let controls = a3012Nodes(view).filter { $0.id == "drawer.place.settings" }
    #expect(controls.count == 1 && row.spoken == "Place, Settings, Accounts, voice, notifications")
    let button = try #require(controls.first)
    #expect(button.press())
    #expect(opened)
}
#endif
