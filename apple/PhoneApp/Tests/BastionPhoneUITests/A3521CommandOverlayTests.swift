import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3521_suggestionsAreReadOnlyUntilPickedAndRequireAnExactProject() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let fixture = try FixtureHost.folder(in: folder.url)
    let wire = NeedsYouFixture.dialer(FixtureDialer(world: FixtureWorld()), setupFailed: false)
    let model = PhoneModel(
        records: fixture.records, pairing: fixture.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in wire },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    await phoneEventually("paired drawer") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    let before = model.hosts.first?.work.workspaces
    var started: [String] = []
    let search = PhoneDrawerActionSearch(model: model, talkReady: { true }, start: { started.append($0.choice.name) })
    let actions = PhoneDrawerActions(talk: { Issue.record("Unexpected recording") }, canOpenPlaces: { true }, searchActions: search)
    var values = PhoneDrawerValues(
        rows: PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date()),
        groupHosts: PhoneDrawerGroups.live(model))
    let home = search.suggestions(in: values)
    #expect(Set(home.map(\.id.action)) == ["talk", "create", "merge"])
    #expect(search.find("", in: values).isEmpty)
    values.place = .workspace(recordID: "fixture", workspaceID: "ws-tie", chatID: "tab-rule")
    let choices = search.suggestions(in: values)
    let project = try #require(choices.first { $0.id.action == "new" })
    #expect(project.id.record == "fixture" && project.id.item == "proj-fixture")
    values.talking = true
    #expect(!search.suggestions(in: values).contains { $0.id.action == "talk" })
    let chat = values.place
    func pick(_ place: PhoneDrawerPlace, _ text: String = "") {
        search.open(project, query: text, term: "", actions: actions, suggestedAt: place) {}
    }
    pick(.dashboard)
    pick(chat, "next")
    pick(.workspace(recordID: "other", workspaceID: "ws-tie", chatID: "tab-rule"))
    #expect(started.isEmpty && model.chat == nil)
    pick(chat)
    #expect(started == ["bastion"] && model.hosts.first?.work.workspaces == before)
    await model.stop()
    pick(chat)
    #expect(started == ["bastion"])
}

@MainActor @Test func a3521_recentsOrderActivityExcludeTheCurrentChatAndKeepRecordsSeparate() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    var snapshot = phoneSnapshot()
    snapshot.projects[0].kind = .git
    let now = Date()
    let time = UInt64(now.timeIntervalSince1970 * 1000)
    snapshot.chats[0].activeMs = time - 100
    var other = snapshot.chats[0]
    other.chatID = "sibling"
    other.activeMs = time - 200
    snapshot.chats.append(other)
    for (number, age) in [3, 5, 1, 4, 2].enumerated() {
        var row = snapshot.workspaces[0]
        row.workspaceID = "branch-\(number)"
        var chat = other
        chat.chatID = "chat-\(row.workspaceID)"
        chat.workspaceID = row.workspaceID
        chat.activeMs = time - UInt64(age)
        snapshot.chats.append(chat)
        snapshot.workspaces.append(row)
    }
    await host.set(snapshot: snapshot)
    let record = try await pairedRecord(id: "home", host: host, keys: keys)
    let url = try #require(URL(string: "ws://127.0.0.1:7434/v1/socket"))
    let office = try await pairedRecord(id: "office", name: "Office", url: url, host: host, keys: keys)
    try folder.records.save([record, office])
    let model = phoneModel(folder, host: host, keys: keys)
    model.start()
    await phoneEventually("paired Macs") { model.hosts.count == 2 && model.hosts.allSatisfy { $0.state == .ready && !$0.catchingUp } }
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: now)
    let current = try #require(rows.first { $0.recordID == "home" && $0.workspace.id == "ws-1" })
    var values = PhoneDrawerValues(
        rows: rows.filter { $0.recordID == "home" }, place: .workspace(recordID: "home", workspaceID: "ws-1", chatID: "chat-1"),
        groupHosts: PhoneDrawerGroups.live(model))
    let items = PhoneCommandRecent.list(in: values, at: now)
    #expect(items.map(\.row.workspace.id) == ["ws-1", "branch-2", "branch-4", "branch-0"])
    #expect(items.first?.chat.id == "sibling" && items.first?.sibling == true)
    #expect(items.filter(\.sibling).count == 1)

    var remote = try #require(rows.first { $0.recordID == "office" && $0.workspace.id == "ws-1" })
    values.rows = [current, remote]
    let pair = PhoneCommandRecent.list(in: values, at: now)
    #expect(pair.map(\.source.recordID) == ["home", "office"])
    #expect(pair.last?.chat.id == "chat-1" && pair.last?.sibling == false)
    remote.fromSyncedHost = false
    values.rows = [current, current, remote]
    #expect(PhoneCommandRecent.list(in: values, at: now).isEmpty)
    var opened: [String] = []
    let actions = PhoneDrawerActions(
        openWorkspace: { row, _ in opened.append(row.recordID) }, canOpenPlaces: { true },
        searchActions: PhoneDrawerActionSearch(model: model, talkReady: { false }, start: { _ in Issue.record("Unexpected create") }))
    let chosen = try #require(pair.last)
    chosen.row.openSelection(chosen.chat, source: chosen.source, actions: actions) {}
    #expect(opened == ["office"])
    await model.stop()
    chosen.row.openSelection(chosen.chat, source: chosen.source, actions: actions) {}
    #expect(opened == ["office"])
}

@MainActor @Test func a3521_accessibleCancelAtNarrowWidthsAndLargeType() throws {
    for size: DynamicTypeSize in [.large, PhoneTheme.largestTextSize] {
        var dismissed = false
        let commands = PhoneCommandOverlay(values: PhoneDrawerValues(), actions: PhoneDrawerActions()) { dismissed = true }
        let (window, view) = PhoneSnapshot.laidOutView(of: commands.frame(width: 320, height: 480), dynamicTypeSize: size)
        defer { window.orderOut(nil) }
        let nodes = a3012Nodes(view)
        #expect(nodes.contains { $0.id == "commands.search" })
        let cancel = try #require(nodes.first { $0.id == "commands.cancel" })
        #expect(!dismissed)
        #expect(cancel.press())
        #expect(dismissed)
    }
}
