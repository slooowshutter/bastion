import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3501Host(_ id: String) -> PhoneHost {
    var host = NeedsYouChiefSample.host
    host.record.id = id
    host.record.name = "Mac " + id
    host.record.firstHostID = "paired-" + id
    host.work = WorkState()
    let snapshot = phoneSnapshot(chatState: .requiresAction)
    host.work.projects = snapshot.projects
    host.work.workspaces = snapshot.workspaces
    host.work.chats = snapshot.chats
    host.work.chats[0].pendingApprovals = 1
    host.work.chats[0].activeMs = 20
    return host
}

@MainActor private func a3501Values(_ hosts: [PhoneHost]) -> PhoneHomeValues {
    let now = Date()
    let rows = PhoneRoot.drawerRows(hosts: hosts, facts: [:], now: now)
    let needs = NeedsYouValues.of(hosts: hosts, facts: [:], answers: .init(), now: now)
    let connection = Connection(dialer: FixtureDialer(), credentials: Credentials(deviceID: BastionID.make(), token: BastionID.make(), build: "test"))
    let sources = hosts.map { PhoneDrawerGroups($0, machine: $0.record.name, connection: connection) }
    let cards = PhoneHomeNeedsChat.cards(rows + rows, hosts: hosts, sources: sources, failed: [:], preview: true)
    return .of(rows: rows, needsYou: needs, machines: [], hosts: hosts, attention: cards)
}

@MainActor @Test func a3501_onlyTheFirstTwoWaitsHaveTheirOwnVerifiedRows() throws {
    var first = a3501Host("a")
    var other = first.work.chats[0]
    other.chatID = "early"
    other.activeMs = 1
    other.title = "Oldest"
    first.work.chats.append(other)
    let second = a3501Host("b")
    let home = a3501Values([second, first])
    #expect(home.attention.map(\.chatID) == ["early", "chat-1"])
    #expect(home.attention.map(\.row.recordID) == ["a", "a"])
    #expect(home.attention.first?.title == "Oldest")
    let waiting = try #require(home.waiting)
    #expect(waiting.total == 3 && waiting.more == 1 && waiting.asks.count == 2)
    first.work.chats.removeLast()
    let paired = a3501Values([second, first])
    for card in paired.attention {
        let ask = try #require(paired.waiting?.asks[card.ref])
        #expect(ask.recordID == card.row.recordID && ask.chatID == card.chatID)
    }
    #expect(paired.waiting?.more == 0)
    first.work.chats[0].pendingApprovals = 0
    first.work.chats[0].state = .idle
    #expect(a3501Values([second, first]).attention.map(\.row.recordID) == ["b"])
}

@MainActor @Test func a3501_commandIdentityTracksAccountWorkspaceSnapshotAndReconnect() throws {
    let host = a3501Host("a")
    let ask = try #require(a3501Values([host]).waiting?.asks.values.first)
    func target(_ host: PhoneHost, generation: Int = 0) -> NeedsYouCommandTarget? {
        NeedsYouCommandTarget(ask, on: host, connection: ObjectIdentifier(NSObject.self), generation: generation)
    }
    let current = try #require(target(host))
    #expect(current != target(host, generation: 1))
    let changes: [(inout PhoneHost) -> Void] = [
        { $0.work.chats[0].account = "changed" }, { $0.work.chats[0].agent = "other" },
        { $0.work.workspaces[0].createdMs += 1 }, { $0.host.epoch = 7 },
        { $0.work.chats[0].lastSeq += 1 }, { $0.work.chats[0].state = .UNRECOGNIZED(123) },
        { $0.work.chats += $0.work.chats }, { $0.work.workspaces += $0.work.workspaces },
        { $0.record.firstHostID = "different" }, { $0.catchingUp = true }, { $0.row = .unreachable },
    ]
    for change in changes {
        var changed = host
        change(&changed)
        #expect(target(changed) != current)
    }
    let unsupported = a710_request(input: #"{"command":"swift test","extra":true}"#)
    #expect(NeedsYouApproval(unsupported, for: current) == nil)
}

@MainActor @Test func a3501_limitUsesTheStoppedChatOnItsOwnMac() throws {
    var stopped = a3501Host("home")
    stopped.work.chats[0].pendingApprovals = 0
    stopped.work.chats[0].state = .limitWait
    stopped.work.chats[0].account = "local"
    let current = a3501Values([a3501Host("other"), stopped])
    let card = try #require(current.attention.first { $0.status == .limit })
    let ask = try #require(current.waiting?.asks[card.ref])
    let chat = try #require(ask.stoppedAtLimit)
    #expect(ask.recordID == "home" && chat.account == "local")
    #expect(NeedsYouLimitCard.explanation(chat, now: Date()).contains("local"))
    #expect(NeedsYouLimitTarget(ask, host: stopped, connection: ObjectIdentifier(NSObject.self), generation: 1) == nil)
    stopped.work.chats[0].continuesAtMs = 1
    #expect(a3501Values([stopped]).attention.isEmpty)
}

@MainActor @Test func a3501_readingTheVerifiedCommandNeverChangesTheVisibleChatOrAnswersIt() async throws {
    let session = a710_session(a710_request(input: #"{"command":"swift test"}"#))
    let setup = try await A710Setup.make(session: session, bundle: nil, inFront: true)
    defer { Task { await setup.end() } }
    try await setup.upsert(.requiresAction, pending: 1, lastSeq: 1)
    let model = setup.model
    func cards() -> [PhoneHomeNeedsChat] {
        PhoneHomeNeedsChat.live(PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date()), model: model)
    }
    await phoneEventually("Pending chat on Home") { cards().count == 1 }
    let card = try #require(cards().first)
    let ask = try #require(NeedsYouValues.of(hosts: model.hosts, facts: [:], answers: .init(), now: Date()).asks.first)
    let target = try #require(NeedsYouCommandTarget.current(ask, model: model))
    let verified = await NeedsYouApproval.read(ask, target: target, from: setup.notifier)
    #expect(verified?.command == "swift test")
    #expect(model.chat == nil && card.current(model))
    try await setup.upsert(.idle, lastSeq: 2)
    await phoneEventually("The card clears when another viewer answers") { cards().isEmpty }
    #expect(!card.current(model))
    let gone = await NeedsYouApproval.read(ask, target: target, from: setup.notifier)
    #expect(gone == nil)
    #expect(await setup.answers().isEmpty)
}

#if os(macOS)
import AppKit

@MainActor @Test func a3501_theQueueAndExactChatRemainAccessibleAtNarrowWidths() throws {
    let home = a3501Values([a3501Host("a"), a3501Host("b")])
    for size in [DynamicTypeSize.large, PhoneTheme.largestTextSize] {
        var opened = 0
        let screen = PhoneHomeScreen(
            values: home, actions: PhoneHomeActions(openNeedsYou: { opened += 1 }), shown: false
        ).frame(width: 320)
        let (window, view) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: size)
        defer { window.orderOut(nil) }
        let nodes = a3012Nodes(view)
        let all = try #require(nodes.first { $0.id == "home.needsYou" })
        let chat = try #require(nodes.first { $0.id == "home.waiting.b/ws-1.chat-1" })
        let words = chat.object.accessibilityLabel?() ?? ""
        #expect(words.contains("Mac b") && words.contains("Tie-break rule") && words.contains("Standings tie-break"))
        #expect(!nodes.contains { $0.id == "needsYou.allow" || $0.id == "needsYou.deny" })
        #expect(all.press() && opened == 1)
    }
}
#endif
