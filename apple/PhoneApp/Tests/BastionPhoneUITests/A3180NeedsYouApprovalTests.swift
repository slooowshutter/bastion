import BastionKit
import Foundation
import Testing

@testable import BastionPhoneUI

@MainActor private func a3180Host() -> (PhoneHost, NeedsYouAsk) {
    var host = NeedsYouChiefSample.host
    host.record.id = "office"
    host.record.firstHostID = "paired"
    host.catchingUp = false
    host.state = .ready
    host.work = WorkState()
    host.work.workspaces = [.with {
        $0.projectID = "project"
        $0.workspaceID = "ws"
        $0.name = "Settings"
        $0.state = .ready
    }]
    host.work.chats = [.with {
        $0.chatID = "chat"
        $0.workspaceID = "ws"
        $0.pendingApprovals = 1
        $0.lastSeq = 10
    }]
    return (host, NeedsYouAsk(
        recordID: "office", workspaceID: "ws", chatID: "chat", workspace: "Settings",
        chat: "Styles", line: "", age: "now", machine: .home))
}

@MainActor @Test func a3180_onlyEntireKnownCommandsAndTheExactRequestAreEligible() throws {
    let (host, ask) = a3180Host()
    let target = try #require(NeedsYouCommandTarget(ask, on: host, connection: ObjectIdentifier(NSObject.self)))
    let request = BNApprovalRequested.with {
        $0.requestID = "waiting"
        $0.toolName = "Bash"
        $0.options = [.allowOnce, .deny]
        $0.inputJson = #"{"command":"swift test"}"#
    }
    let card = try #require(NeedsYouApproval(request, for: target))
    #expect(card.command == "swift test")
    var other = request
    other.inputJson = #"{"command":"swift build"}"#
    #expect(card != NeedsYouApproval(other, for: target))
    let changes: [(inout BNApprovalRequested) -> Void] = [
        { $0.requestID = "" }, { $0.inputCut = true }, { $0.server = "remote" },
        { $0.toolName = "Other" }, { $0.options = [.deny] }, { $0.options.append(.UNRECOGNIZED(123)) },
        { $0.inputJson = #"{"command":"swift test","extra":true}"# },
        { $0.inputJson = #"{"command":"  "}"# }, { $0.inputJson = "{}" },
    ]
    for change in changes {
        var next = request
        change(&next)
        #expect(NeedsYouApproval(next, for: target) == nil)
    }
}

@MainActor @Test func a3180_identityIncludesPairingBranchChatAndConnection() throws {
    var (host, ask) = a3180Host()
    func current() -> NeedsYouCommandTarget? {
        NeedsYouCommandTarget(ask, on: host, connection: ObjectIdentifier(NSObject.self))
    }
    let target = try #require(current())
    #expect(target != NeedsYouCommandTarget(ask, on: host, connection: ObjectIdentifier(NSString.self)))
    host.record.firstHostID = "different"
    #expect(current() != target)
    host.record.firstHostID = "paired"
    host.work.chats[0].lastSeq += 1
    #expect(current() != target)
    host.work.chats[0].lastSeq -= 1
    host.work.workspaces[0].branch = "changed"
    #expect(current() != target)
    host.catchingUp = true
    #expect(current() == nil)
    host.catchingUp = false
    ask.recordID = "home"
    #expect(current() == nil)
    ask.recordID = "office"
    host.work.chats[0].pendingApprovals = 0
    #expect(current() == nil)
}
