import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3502Host(_ id: String) -> PhoneHost {
    var host = NeedsYouChiefSample.host
    host.record.id = id
    host.record.name = "Desk \(id)"
    let snapshot = phoneSnapshot(chatState: .running)
    host.work = WorkState()
    host.work.projects = snapshot.projects
    host.work.workspaces = snapshot.workspaces
    var first = snapshot.chats[0]
    first.title = "Default conversation"
    first.activeMs = 10
    var second = first
    second.chatID = "earlier"
    second.createdMs = 3
    second.activeMs = 6
    second.title = "Review badges"
    host.work.chats = [first, second]
    return host
}

@MainActor @Test func a3502_matchingChildrenUseBothMacAndWorkspaceEvenWhenCollapsed() throws {
    let a = a3502Host("A")
    let b = a3502Host("B")
    let rows = PhoneRoot.drawerRows(hosts: [a, b], facts: [:], now: Date())
    let values = PhoneDrawerValues(rows: rows, groupHosts: [
        PhoneDrawerGroups(a, machine: "Studio", connection: nil),
        PhoneDrawerGroups(b, machine: "Mini", connection: nil),
    ])
    let hits = PhoneDrawerSearchChat.find("  BADge\n", in: values)
    #expect(Set(hits.map(\.id)).count == 2)
    #expect(hits.map(\.chat.id) == ["earlier", "earlier"])
    #expect(Set(hits.map(\.machine)) == ["Studio", "Mini"])
    let hit = try #require(hits.first { $0.row.recordID == a.id })
    let view = PhoneDrawerSearchRow(chat: hit) {}
    #expect(view.spoken.contains(hit.row.workspace.name))
    #expect(view.spoken.contains("Studio"))
    #expect(view.title == "Review badges")
    #expect(hit.row.containsChat(hit.chat.id, on: [b, a]))
    #expect(!hit.row.containsChat(hit.chat.id, on: [b]))
    #expect(PhoneDrawerSearchChat.find(" \n ", in: values).isEmpty)
    var single = hit.row
    single.chats = [hit.chat]
    #expect(PhoneDrawerSearchChat.find("badge", in: PhoneDrawerValues(rows: [single])).isEmpty)
}

@MainActor @Test func a3502_aStaleHitDoesNotFallBackToAnotherChat() throws {
    let host = a3502Host("A")
    let rows = PhoneRoot.drawerRows(hosts: [host], facts: [:], now: Date())
    let hit = try #require(PhoneDrawerSearchChat.find("review", in: PhoneDrawerValues(rows: rows)).first)
    let invalid: [(inout PhoneHost) -> Void] = [
        { $0.work.chats.removeLast() }, { $0.work.chats[1].title = "Renamed" },
        { $0.work.chats[1].createdMs += 1 }, { $0.work.chats[1].workspaceID = "another" },
        { $0.work.workspaces[0].createdMs += 1 }, { $0.work.workspaces[0].state = .archived },
        { $0.work.workspaces[0].projectID = "elsewhere" }, { $0.work.projects[0].chief = true },
    ]
    for update in invalid {
        var changed = host
        update(&changed)
        #expect(!hit.row.containsChat(hit.chat.id, on: [changed]))
    }
}
