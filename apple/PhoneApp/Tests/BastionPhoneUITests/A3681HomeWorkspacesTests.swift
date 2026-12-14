import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

private let now81 = Date(timeIntervalSince1970: 1_790_000_000)

@MainActor private func host81(_ name: String) -> PhoneHost {
    var mac = NeedsYouChiefSample.host
    mac.record.id = name
    mac.record.name = name
    mac.record.firstHostID = "host-" + name
    mac.host.epoch = 1
    var sample = phoneSnapshot()
    sample.projects[0].kind = .git
    sample.workspaces[0].createdMs = 1_789_000_000_000
    mac.work.projects = sample.projects
    mac.work.workspaces = sample.workspaces
    mac.work.chats = []
    return mac
}

@MainActor private func link81() -> Connection {
    Connection(dialer: FixtureDialer(), credentials: Credentials(deviceID: BastionID.make(), token: BastionID.make(), build: "test"))
}

@MainActor private func details81(_ hosts: [PhoneHost], _ link: Connection, generation: Int = 0) -> PhoneAgentDetails {
    let rows = PhoneRoot.drawerRows(hosts: hosts, facts: [:], now: now81)
    let sources = hosts.map { PhoneDrawerGroups($0, machine: $0.record.name, connection: link) }
    return PhoneAgentDetails(home: .of(rows: rows, needsYou: 0, machines: []), hosts: hosts, sources: sources,
                             generations: ["Home": generation])
}

@MainActor @Test func a3681_newestValidChatPerWorkspaceThenUnknownOnTheRightMac() throws {
    var first = host81("Home")
    let empty = host81("Other")
    let link = link81()
    var waiting = phoneSnapshot(chatState: .requiresAction).chats[0]
    waiting.activeMs = 1_789_999_999_000
    waiting.pendingApprovals = 1
    var future = waiting
    future.activeMs = .max
    future.chatID = "future"
    first.work.chats = [waiting, future]
    var second = host81("Work")
    waiting.activeMs += 500
    second.work.chats = [waiting]
    var reversed = host81("Bad")
    waiting.activeMs = reversed.work.workspaces[0].createdMs - 1
    reversed.work.chats = [waiting]
    let details = details81([empty, second, reversed, first], link)
    let sorted = details.byActivity(at: now81)
    try #require(sorted.map(\.workspace.machine) == ["Work", "Home", "Bad", "Other"])
    #expect(sorted[1].workspace.row.workspace.state == .needsYou)
    #expect(sorted[1].workspace.project == "bastion")
    #expect(sorted[1].activity == now81.addingTimeInterval(-1))
    #expect(sorted.suffix(2).allSatisfy { $0.activity == nil })
    #expect(sorted.last?.workspace.row.chats.isEmpty == true)
}

@MainActor @Test func a3681_duplicateOrReplacedWorkspaceCannotBeRetargeted() throws {
    let mac = host81("Home")
    let link = link81()
    let workspace = try #require(details81([mac], link).activeWorkspaces.values.first)
    #expect(details81([mac], link).current(workspace) != nil)
    #expect(details81([mac, mac], link).activeWorkspaces.isEmpty)
    #expect(details81([mac], link81()).current(workspace) == nil)
    #expect(details81([mac], link, generation: 1).current(workspace) == nil)
    let replacements: [(inout PhoneHost) -> Void] = [
        { $0.record.firstHostID = "new" }, { $0.host.epoch = 2 }, { $0.catchingUp = true },
        { $0.state = .disconnected }, { $0.work.workspaces[0].state = .archived },
        { $0.work.workspaces[0].createdMs += 1 }, { $0.work.workspaces[0].branch = "other" },
        { $0.work.projects[0].createdMs += 1 }, { $0.work.projects[0].organizationID = "other" },
        { $0.work.projects[0].chief = true }, { $0.work.projects.append(mac.work.projects[0]) },
        { $0.work.workspaces.append(mac.work.workspaces[0]) }
    ]
    for replace in replacements {
        var changed = mac
        replace(&changed)
        #expect(details81([changed], link).current(workspace) == nil)
    }
}

#if os(macOS)
import AppKit

@MainActor @Test func a3681_largeTypeWithoutRecentChatsStillOpensTheExactWorkspace() async throws {
    let details = details81([host81("Home")], link81())
    var opened = [String]()
    let screen = VStack(alignment: .leading) {
        PhoneHomeWorkspaces(cards: [], details: details, now: now81, shown: true,
                            open: { _, _ in Issue.record("Unexpected chat"); return false },
                            openWorkspace: { opened.append($0.row.id) }, inspect: { _ in Issue.record("Unexpected agent") })
    }.frame(width: 310)
    let image = try PhoneSnapshot.png(drawing: screen, dynamicTypeSize: PhoneTheme.largestTextSize)
    Attachment.record(image, named: "a3681-no-recent-large.png")
    let (window, root) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func button(_ id: String) -> A3012Node? { a3012Nodes(root).first { $0.id == id } }
    let row = "home.workspace.Home/ws-1"
    #expect(button(row) == nil)
    let toggle = try #require(button("home.workspaces.toggle"))
    try #require(toggle.press())
    await phoneEventually("workspace without a chat") { button(row) != nil }
    let entry = try #require(button(row))
    #expect(button("inspect.home.Home/ws-1") == nil)
    #expect(opened.isEmpty)
    #expect(entry.press())
    #expect(opened == ["Home/ws-1"])
}
#endif
