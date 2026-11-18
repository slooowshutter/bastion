import Foundation
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

// Tests of card A807 for what the acceptance test does not reach.

private let a807xNow = Date(timeIntervalSince1970: 1_800_000_000)

private func a807xHost(_ snapshot: PWHostSnapshot) throws -> PhoneHost {
    let url = try #require(URL(string: "ws://100.64.0.1:7433/v1/socket"))
    let record = HostRecord(id: "rec-home", name: "home-mac", shortName: "home", colorHex: "#4ade80", endpoint: .webSocket(url: url), deviceID: "d-home")
    var reset = PWHostMessage()
    reset.resumeReset.handle = 1
    reset.resumeReset.host.snapshot = snapshot
    var host = HostState()
    _ = HostStore.reduce(&host, reset)
    var work = WorkState()
    _ = WorkStore.reduce(&work, reset)
    return PhoneHost(record: record, state: .ready, row: nil, host: host, work: work, catchingUp: false)
}

@MainActor @Test func a807_movingWithAChatThatNeedsTheOwnerStillSaysMoving() throws {
    var snapshot = phoneSnapshot(chatState: .requiresAction)
    snapshot.chats[0].pendingApprovals = 1
    snapshot.workspaces[0].state = .moving
    snapshot.workspaces[0].step = .moveOut
    let host = try a807xHost(snapshot)
    let facts = ["chat-1": PhoneChatFacts(seenSeq: 0, lastTurnFailed: false, approvalTool: "Bash")]
    let row = PhoneRoot.workspace(snapshot.workspaces[0], on: host, chats: snapshot.chats, facts: facts, now: a807xNow)
    #expect(row.detail == "Moving")
    #expect(row.state == .working)

    // The sort: a ready workspace that needs the owner still comes before the moving one.
    var needs = row
    needs.id = "ws-other"
    needs.state = .needsYou
    #expect(PhoneAgentState.needsYou.rawValue < row.state.rawValue)
    #expect(needs.state.rawValue < row.state.rawValue)
}

@MainActor @Test func a807_movedRowIsIdleAndOtherwiseTheRowOfAReadyWorkspace() throws {
    var snapshot = phoneSnapshot(chatState: .requiresAction)
    snapshot.chats[0].pendingApprovals = 1
    snapshot.workspaces[0].state = .moved
    let host = try a807xHost(snapshot)
    let moved = PhoneRoot.workspace(snapshot.workspaces[0], on: host, chats: snapshot.chats, facts: [:], now: a807xNow)
    snapshot.workspaces[0].state = .ready
    let ready = PhoneRoot.workspace(snapshot.workspaces[0], on: host, chats: snapshot.chats, facts: [:], now: a807xNow)
    #expect(moved.detail == "Moved")
    #expect(moved.state == .idle)
    // Whole row equal but the line and the dot: the row carries nothing new to open.
    var same = moved
    same.detail = ready.detail
    same.state = ready.state
    #expect(same == ready)
}
