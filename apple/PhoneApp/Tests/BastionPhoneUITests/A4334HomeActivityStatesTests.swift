import Foundation
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

private let end4334: UInt64 = 1_790_000_000_000
private let now4334 = Date(timeIntervalSince1970: Double(end4334) / 1000)

private func row4334(_ record: String, _ state: PhoneAgentState, at ms: UInt64 = end4334,
                     finish: UInt64? = nil) -> PhoneDrawerRow {
    var chat = PhoneDrawerChat(id: "same", title: "Changes", state: state, age: "", activeMs: ms, createdMs: 1)
    if let finish {
        chat.outcome = .with { $0.seq = 2; $0.status = .completed; $0.completedMs = finish }
    }
    return PhoneDrawerRow(recordID: record, workspace: PhoneSample.chatWorkspace, projectID: "app",
                          chats: [chat], fromSyncedHost: true)
}

@Test func a4334_oneStatePerDisplayedChatUsesTheSameClockForCompletionAndActivity() {
    let edge = end4334 - PhoneActivity.hourMs * UInt64(PhoneActivity.hourCount)
    let fast = row4334("fast", .unread, at: end4334 + 600_000, finish: edge + 600_001)
    let slow = row4334("slow", .idle, at: end4334 - 600_000, finish: edge - 600_000)
    let rows = [fast, slow, fast, row4334("fast", .failed, at: end4334), row4334("waiting", .needsYou),
                row4334("expired", .failed, at: edge), row4334("future", .needsYou, at: end4334 + 1)]
    for order in [rows, Array(rows.reversed())] {
        let home = PhoneHomeValues.of(rows: order, needsYou: 0, machines: [])
        let report = PhoneActivity(home: home, now: now4334, clocks: [
            "fast": .init(recordID: "fast", offset: 600), "slow": .init(recordID: "slow", offset: -600)
        ])
        #expect(report.count == 3 && report.invalidTimes)
        #expect(report.completed == 1 && report.waiting == 1 && report.failed == 0)
    }
}

@MainActor @Test func a4334_realDrawerRequiresACurrentOutcomeForCompletionAndRespectsSetAside() {
    var mac = NeedsYouChiefSample.host
    mac.record.firstHostID = "paired"
    mac.host.epoch = 1
    let snapshot = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make(), lastSeq: 2)
    mac.work.projects = snapshot.projects
    mac.work.projects[0].kind = .git
    mac.work.workspaces = snapshot.workspaces
    mac.work.workspaces[0].createdMs = 1
    let statuses: [BNTurnStatus?] = [.completed, .failed, .failed, .interrupted, .maxTurns, .UNRECOGNIZED(99), nil]
    mac.work.chats = statuses.map { status in
        var chat = snapshot.chats[0]
        chat.chatID = BastionID.make()
        chat.createdMs = 2
        chat.activeMs = end4334
        if let status {
            chat.lastTurn = .with { $0.status = status; $0.seq = 2; $0.completedMs = end4334 }
        }
        return chat
    }
    mac.work.chats[2].failureSetAside = true
    func report() -> PhoneActivity {
        let rows = PhoneRoot.drawerRows(hosts: [mac], facts: [:], now: now4334)
        return PhoneActivity(home: .of(rows: rows, needsYou: 0, machines: []), now: now4334)
    }
    let live = report()
    #expect(live.count == statuses.count && live.failed == 1 && live.completed == 1 && live.waiting == 0)
    mac.work.chats[0].state = .running
    mac.work.chats[1].pendingApprovals = 1
    let changed = report()
    #expect(changed.completed == 0 && changed.failed == 0 && changed.waiting == 1)
    mac.catchingUp = true
    let stale = report()
    #expect(stale.count == live.count && stale.completed == 0 && stale.failed == 0 && stale.waiting == 0)
}

@Test func a4334_incompleteActivityDoesNotAssignUnknownStatesToCompleted() {
    var home = PhoneHomeValues.of(rows: [
        row4334("idle", .idle), row4334("unread", .unread), row4334("busy", .working, finish: end4334),
        row4334("bad", .idle, finish: end4334 + 1), row4334("offline", .failed), row4334("behind", .needsYou)
    ], needsYou: 0, machines: [.init(recordID: "offline", machine: .work, address: "", link: .connecting)])
    home.syncedRecordIDs = Set(home.rows.dropLast().map(\.recordID))
    let report = PhoneActivity(home: home, now: now4334)
    #expect(report.stale && report.count == 6)
    #expect(report.completed == 0 && report.failed == 0 && report.waiting == 0)
}

#if os(macOS)
import AppKit

@MainActor @Test func a4334_narrowCardReadsTheLatestStatesAndStillOpensTheHours() throws {
    let rows = [row4334("a", .needsYou), row4334("b", .failed), row4334("c", .failed),
                row4334("d", .idle, finish: end4334)]
    for shown in [rows, []] {
        let home = PhoneHomeValues.of(rows: shown, needsYou: 0, machines: [
            .init(recordID: "elsewhere", machine: .home, address: "", link: .connecting)
        ])
        let report = PhoneActivity(home: home, now: now4334)
        var opened = false
        let card = PhoneActivityCard(activity: report) { opened = true }.frame(width: 320)
        let (window, root) = PhoneSnapshot.laidOutView(of: card, dynamicTypeSize: PhoneTheme.largestTextSize)
        defer { withExtendedLifetime(window) {} }
        let nodes = a3012Nodes(root)
        #expect(!opened && nodes.contains { $0.id == "activity.stale" })
        let summary = nodes.first { $0.id == "home.activity.states" }
        if shown.isEmpty {
            #expect(summary == nil)
        } else {
            let item = try #require(summary)
            let label: String? = item.object.accessibilityLabel?() ?? nil
            let spoken = try #require(label)
            #expect(spoken.contains("last 24 hours") && spoken.contains("1 completed, 1 waiting, 2 failed"))
            #expect(nodes.first { $0.id == "home.activity.chats" }?.press() == true && opened)
        }
    }
}
#endif
