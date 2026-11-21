import Foundation
import Testing

@testable import PitwallKit
@testable import PitwallPhoneUI

// Acceptance test of card A807: the phone shows a workspace in `MOVING` as
// "Moving" and one in `MOVED` as "Moved" (CONTRACTS-8.md section 9). The
// test first calls the function of A807, so before the card it stops at
// `notBuilt("A807")`.

private let a807Now = Date(timeIntervalSince1970: 1_800_000_000)

/// A host as the model holds it after the reset of `snapshot`.
private func a807Host(_ snapshot: PWHostSnapshot) throws -> PhoneHost {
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

@MainActor @Test func a807_movingAndMovedRows() throws {
    #expect(PhoneMoveRows.detail(of: .moving) == "Moving")
    #expect(PhoneMoveRows.detail(of: .moved) == "Moved")
    for state: PWWorkspaceState in [.ready, .creating, .failed, .archiving, .archived, .restoring] {
        #expect(PhoneMoveRows.detail(of: state) == nil, "\(state)")
    }

    // The rows of the list: both are listed, each with its word.
    var snapshot = phoneSnapshot()
    var moving = snapshot.workspaces[0]
    moving.state = .moving
    moving.step = .moveOut
    moving.moveID = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
    var moved = snapshot.workspaces[0]
    moved.workspaceID = "ws-2"
    moved.state = .moved
    moved.movedToHostID = "99999999-8888-4777-8666-555555555555"
    snapshot.workspaces = [moving, moved]
    let host = try a807Host(snapshot)
    #expect(PhoneRoot.isListed(moving) && PhoneRoot.isListed(moved))
    let movingRow = PhoneRoot.workspace(moving, on: host, chats: snapshot.chats, facts: [:], now: a807Now)
    #expect(movingRow.detail == "Moving")
    let movedRow = PhoneRoot.workspace(moved, on: host, chats: [], facts: [:], now: a807Now)
    #expect(movedRow.detail == "Moved")
}
