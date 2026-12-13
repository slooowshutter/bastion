import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3108_lineCountsFollowTheHostEvenWhenWorkspaceIDsMatch() throws {
    var home = NeedsYouChiefSample.host
    let space = try #require(phoneSnapshot(chatState: .idle).workspaces.first)
    home.work.workspaces = [space]
    home.work.progress[space.workspaceID] = .with {
        $0.workspaceID = space.workspaceID
        $0.linesAdded = 5_643
        $0.linesRemoved = 91
    }
    var other = home
    other.record.id = "other"
    other.work.progress[space.workspaceID]?.linesAdded = 0
    other.work.progress[space.workspaceID]?.linesRemoved = 4
    let now = NeedsYouChiefSample.now
    let list = PhoneRoot.workspacesValues(hosts: [home, other], facts: [:], notificationsOff: false, now: now)
    let first = try #require(list.recordIDs.firstIndex(of: home.id))
    let second = try #require(list.recordIDs.firstIndex(of: other.id))
    #expect(list.workspaces[first].added == 5_643 && list.workspaces[first].removed == 91)
    #expect(list.workspaces[second].added == 0 && list.workspaces[second].removed == 4)
    let chat = PhoneRoot.workspace(space, on: home, chats: [], facts: [:], now: now)
    #expect(chat.added == 5_643 && chat.removed == 91)
}

@MainActor @Test func a3108_unavailableOrCleanDiffHasNoCountsToShow() throws {
    var host = NeedsYouChiefSample.host
    let space = try #require(phoneSnapshot(chatState: .idle).workspaces.first)
    var clean = BNWorkspaceProgress()
    clean.workspaceID = space.workspaceID
    clean.linesAdded = 0
    clean.linesRemoved = 0
    for progress in [nil, BNWorkspaceProgress(), clean] {
        host.work.progress[space.workspaceID] = progress
        let row = PhoneRoot.workspace(space, on: host, chats: [], facts: [:], now: NeedsYouChiefSample.now)
        #expect(row.added == 0 && row.removed == 0)
    }
}
