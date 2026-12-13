import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3219Host(_ id: String) -> PhoneHost {
    var host = NeedsYouChiefSample.host
    host.record.id = id
    host.record.firstHostID = "host-\(id)"
    host.record.name = "Mac \(id)"
    host.work = WorkState()
    let snapshot = phoneSnapshot(chatState: .requiresAction)
    host.work.projects = snapshot.projects
    host.work.projects[0].kind = .git
    host.work.workspaces = snapshot.workspaces
    host.work.chats = snapshot.chats
    host.work.chats[0].createdMs = 7
    host.work.chats[0].activeMs = 23
    host.work.chats[0].title = "Content must stay in the chat"
    return host
}

@MainActor private func a3219Cards(_ hosts: [PhoneHost], failed: [PhoneChatRef: PhoneWorkspaceRead] = [:]) -> [PhoneHomeNeedsChat] {
    let rows = PhoneRoot.drawerRows(hosts: hosts, facts: [:], now: Date())
    let connection = Connection(dialer: FixtureDialer(), credentials: Credentials(deviceID: BastionID.make(), token: BastionID.make(), build: "test"))
    let sources = hosts.map { PhoneDrawerGroups($0, machine: $0.record.name, connection: connection) }
    return PhoneHomeNeedsChat.cards(rows + rows, hosts: hosts, sources: sources, failed: failed)
}

@MainActor @Test func a3219_oldestWaitingChatPerWorkspaceKeepsEachMacAndFullTotals() throws {
    var first = a3219Host("a")
    var other = first.work.chats[0]
    other.chatID = "earlier"
    other.activeMs = 11
    other.pendingApprovals = 2
    first.work.chats.append(other)
    var second = a3219Host("b")
    second.work.chats[0].state = .limitWait
    let hosts = [second, first]
    let cards = a3219Cards(hosts)
    #expect(cards.map(\.row.id) == ["a/ws-1", "b/ws-1"])
    #expect(cards.map(\.status) == [.approval(2), .limit])
    #expect(cards.map(\.chatID) == ["earlier", "chat-1"])
    #expect(cards.map(\.context) == ["bastion · Mac a", "bastion · Mac b"])
    #expect(cards.map(\.available) == [true, true])
    let needs = NeedsYouValues.of(hosts: hosts, facts: [:], answers: .init(), now: Date())
    let home = PhoneHomeValues.of(rows: cards.map(\.row), needsYou: needs, machines: [], hosts: hosts, attention: cards)
    let preview = try #require(home.waiting)
    #expect(home.needsYou == 3 && preview.total == 3 && preview.items.isEmpty && preview.more == 1)
    #expect(home.summary.contains("3 items need you"))
    first.work.chats.removeLast()
    #expect(a3219Cards([first]).first?.status == .answer)
    second.work.chats[0].continuesAtMs = 50
    #expect(a3219Cards([second]).isEmpty)
}

@MainActor @Test func a3219_onlyTheExactCurrentFailedTurnCanAppearAndTheBadgeStaysUrgentOnly() throws {
    var first = a3219Host("a")
    first.work.chats[0].state = .exited
    first.work.chats[0].lastSeq = 10
    var second = a3219Host("b")
    second.work.chats = first.work.chats
    let failure = [PhoneChatRef(recordID: first.id, chatID: "chat-1"): PhoneWorkspaceRead(first.work.chats[0])]
    let cards = a3219Cards([second, first], failed: failure)
    #expect(cards.map(\.status) == [.failed] && cards.map(\.row.recordID) == ["a"])
    let needs = NeedsYouValues.of(hosts: [first, second], facts: [:], answers: .init(), now: Date())
    let home = PhoneHomeValues.of(rows: cards.map(\.row), needsYou: needs, machines: [], attention: cards)
    #expect(home.needsYou == 0 && home.waiting?.total == 0 && home.attention.count == 1)
    let invalid: [(inout PhoneHost) -> Void] = [
        { $0.work.chats[0].lastSeq += 1 }, { $0.work.chats[0].createdMs += 1 },
        { $0.work.chats[0].state = .running }, { $0.work.chats[0].state = .unspecified },
        { $0.work.chats[0].workspaceID = "another" }, { $0.work.chats[0].queued = 1 },
        { $0.work.workspaces[0].state = .archived }, { $0.work.projects[0].chief = true },
        { $0.work.chats += $0.work.chats }, { $0.work.workspaces += $0.work.workspaces },
    ]
    for change in invalid {
        var host = first
        change(&host)
        #expect(a3219Cards([host], failed: failure).isEmpty)
    }
    first.work.chats.append(.with {
        $0.chatID = "question"
        $0.workspaceID = "ws-1"
        $0.state = .requiresAction
    })
    #expect(a3219Cards([first], failed: failure).map(\.status) == [.answer])
}

@MainActor @Test func a3219_offlineAndCatchingUpAreLastKnownOnly() throws {
    var offline = a3219Host("a"), stale = a3219Host("b")
    offline.state = .disconnected
    stale.catchingUp = true
    let cards = a3219Cards([offline, stale, a3219Host("c")])
    #expect(cards.map(\.available) == [false, false, true])
    #expect(cards.map { $0.detail.contains("Last known") } == [true, true, false])
}

@MainActor @Test func a3219_watchedFailureAndSupersedingEventsInvalidateOldCardsWithoutSending() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    let host = PhoneTestHost()
    let url = try #require(URL(string: "ws://127.0.0.1:7433/v1/socket"))
    let record = try await pairedRecord(id: "home", url: url, host: host, keys: keys)
    try folder.records.save([record])
    var snapshot = phoneSnapshot()
    snapshot.projects[0].kind = .git
    await host.set(snapshot: snapshot)
    await host.set(session: phoneSession(), for: "chat-1")
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { PhoneTestDialer(host: host, url: $0) }, hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    await phoneEventually("paired Mac") { model.hosts.first?.state == .ready && model.hosts.first?.catchingUp == false }
    func cards() -> [PhoneHomeNeedsChat] {
        let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: model.chatFacts, now: Date())
        return PhoneHomeNeedsChat.live(rows, model: model)
    }
    model.watchChat("chat-1", on: record.id)
    await phoneEventually("the chat is current") { model.chat != nil && !model.chatCatchingUp }
    for event in phoneTurn("one", from: 1, status: .failed) {
        try await host.pushSessionEvent(event, chat: "chat-1")
    }
    await phoneEventually("the watched chat failed") { cards().first?.status == .failed }
    let failed = try #require(cards().first)
    #expect(failed.current(model))
    for event in phoneTurn("two", from: 3, status: .completed) {
        try await host.pushSessionEvent(event, chat: "chat-1")
    }
    await phoneEventually("a new turn removes the failure") { cards().isEmpty && model.dashboardFailures.isEmpty }
    #expect(!failed.current(model))
    var chat = snapshot.chats[0]
    chat.pendingApprovals = 1
    try await host.pushHostEvent(.with { $0.chatUpserted = chat })
    await phoneEventually("one pending approval") { cards().first?.status == .approval(1) }
    let pending = try #require(cards().first)
    #expect(pending.current(model))
    chat.pendingApprovals = 0
    try await host.pushHostEvent(.with { $0.chatUpserted = chat })
    await phoneEventually("approval answered elsewhere") { cards().isEmpty }
    #expect(!pending.current(model))
    for event in phoneTurn("three", from: 5, status: .failed) {
        try await host.pushSessionEvent(event, chat: "chat-1")
    }
    await phoneEventually("another failure") { !model.dashboardFailures.isEmpty }
    try await host.pushHostEvent(.with { $0.chatRemoved.id = "chat-1" })
    await phoneEventually("gone chat clears its evidence") { model.dashboardFailures.isEmpty && cards().isEmpty }
    let commands = await host.commands
    #expect(!commands.contains { command in
        switch command {
        case .answerApproval, .retryChat, .sendPrompt, .checkedChatAction: true
        default: false
        }
    })
    await model.stop()
}

#if os(macOS)
import AppKit

@MainActor @Test func a3219_narrowAndLargeTextOpenTheExactWaitingChat() throws {
    let cards = a3219Cards([a3219Host("a"), a3219Host("b")])
    for size in [DynamicTypeSize.large, PhoneTheme.largestTextSize] {
        var opened = [PhoneChatRef]()
        let screen = PhoneHomeNeedsChats(cards: cards) { card in
            opened.append(PhoneChatRef(recordID: card.row.recordID, chatID: card.chatID))
            return true
        }
        .frame(width: 320)
        let (window, view) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: size)
        defer { withExtendedLifetime(window) {} }
        let button = try #require(a3012Nodes(view).first { $0.id == "home.waiting.b/ws-1.chat-1" })
        #expect(button.press())
        #expect(opened == [PhoneChatRef(recordID: "b", chatID: "chat-1")])
    }
}
#endif
