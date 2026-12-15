import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

private let now4223 = Date(timeIntervalSince1970: 1)

@MainActor private func failure4223() -> PhoneHost {
    var mac = NeedsYouChiefSample.host
    mac.record.firstHostID = "paired"
    mac.host.epoch = 1
    var sample = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make(), lastSeq: 2)
    sample.projects[0].kind = .git
    sample.workspaces[0].createdMs = 2
    sample.chats[0].createdMs = 3
    sample.chats[0].activeMs = 200
    sample.chats[0].lastTurn = .with {
        $0.status = .failed
        $0.seq = 2
        $0.completedMs = 200
    }
    sample.chats[0].failureSetAside = false
    mac.work.projects = sample.projects
    mac.work.workspaces = sample.workspaces
    mac.work.chats = sample.chats
    return mac
}

@MainActor private func home4223(_ hosts: [PhoneHost]) -> PhoneHomeValues {
    let rows = PhoneRoot.drawerRows(hosts: hosts, facts: [:], now: now4223)
    let machines = hosts.map { PhoneMachineRow(recordID: $0.id, machine: .home, address: "", link: PhoneMachineRow.link(of: $0)) }
    var home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: machines)
    home.syncedRecordIDs = Set(hosts.filter { !$0.catchingUp }.map(\.id))
    return home
}

@MainActor @Test func a4223_unopenedFailureStaysUnreadAndOnlyLeavesContinueOnItsOwnMac() throws {
    let mac = failure4223()
    var other = mac
    other.record.id = "office"
    other.record.firstHostID = "office-pairing"
    other.work.chats[0].failureSetAside = true
    let home = home4223([mac, other])
    let chat = try #require(home.rows.first { $0.recordID == mac.id }?.chats.first)
    #expect(chat.state == .unread && chat.unread != nil && chat.displayState == .failed)
    let cards = home.continuations(at: now4223)
    #expect(cards.map(\.row.recordID) == [other.id])
    #expect(cards.first?.row.displayWorkspace.detail == "Failure set aside")
    #expect(cards.first?.chat.unread != nil)
    var mixed = mac
    var sibling = phoneSnapshot(workspace: mac.work.workspaces[0].workspaceID, chat: BastionID.make(), chatState: .running).chats[0]
    sibling.createdMs = 4
    sibling.activeMs = 300
    mixed.work.chats.append(sibling)
    let parallel = home4223([mixed])
    #expect(parallel.rows.first?.displayWorkspace.state == .working)
    #expect(parallel.continuations(at: now4223).isEmpty)
}

@MainActor @Test func a4223_stoppedNewerStartAmbiguousAndStaleReports() throws {
    let mac = failure4223()
    var stopped = mac
    stopped.work.chats[0].lastTurn.status = .interrupted
    stopped.work.chats[0].clearFailureSetAside()
    #expect(home4223([stopped]).continuations(at: now4223).first?.row.displayWorkspace.detail == "Stopped")
    var newer = mac
    let chat = mac.work.chats[0]
    let start = phoneTurn("next", from: 3, status: .completed)[0]
    newer.sessionTurns[chat.chatID] = PhoneLastTurn(start, chat: chat, on: mac)
    let card = try #require(home4223([newer]).continuations(at: now4223).first)
    #expect(card.chat.outcome == nil && card.chat.state == .unread)
    newer.host.epoch = 2
    #expect(home4223([newer]).continuations(at: now4223).isEmpty)
    var duplicate = mac
    duplicate.work.chats.append(chat)
    #expect(home4223([duplicate]).rows.first?.displayWorkspace.state == .unread)
    var stale = mac
    stale.catchingUp = true
    let home = home4223([stale])
    #expect(home.rows.first?.displayWorkspace.state == .unread)
    #expect(home.continuations(at: now4223).isEmpty)
}

#if os(macOS)
import AppKit

@MainActor @Test func a4223_recentAndAllWorkspacesSpeakFailureAndOpenOriginalRow() async throws {
    let mac = failure4223()
    let home = home4223([mac])
    let row = try #require(home.rows.first)
    let chat = try #require(row.chats.first)
    let link = Connection(dialer: FixtureDialer(), credentials: Credentials(deviceID: BastionID.make(), token: "", build: "test"))
    let source = PhoneDrawerGroups(mac, machine: mac.record.name, connection: link)
    let details = PhoneAgentDetails(home: home, hosts: [mac], sources: [source], generations: [:])
    var opened = [PhoneDrawerRow]()
    let screen = VStack(alignment: .leading) {
        PhoneRecent(updates: PhoneActivity(home: home, now: now4223).recent, now: now4223) { route, id in
            #expect(id == chat.id)
            opened.append(route)
            return true
        }
        PhoneHomeWorkspaces(cards: home.continuations(at: now4223), details: details, now: now4223, shown: true,
                            open: { _, _ in false }, openWorkspace: { opened.append($0.row) }, inspect: { _ in })
    }.frame(width: 310)
    let (window, root) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func button(_ id: String) -> A3012Node? { a3012Nodes(root).first { $0.id == id } }
    let recent = try #require(button("home.recent.\(row.id).\(chat.id)"))
    #expect(recent.object.accessibilityLabel?()?.contains("Failed") == true)
    #expect(recent.press())
    let toggle = try #require(button("home.workspaces.toggle"))
    try #require(toggle.press())
    await phoneEventually("workspace") { button("home.workspace." + row.id) != nil }
    let workspace = try #require(button("home.workspace." + row.id))
    #expect(workspace.object.accessibilityLabel?()?.contains("Failed") == true)
    #expect(workspace.press())
    #expect(opened == [row, row])
}
#endif
