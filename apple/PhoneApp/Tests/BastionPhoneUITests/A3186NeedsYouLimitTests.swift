import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor private func a3186Host() -> PhoneHost {
    var host = NeedsYouChiefSample.host
    host.record.id = "home"
    host.record.deviceID = "device"
    host.record.firstHostID = "machine"
    host.catchingUp = false
    host.state = .ready
    host.row = nil
    host.work = WorkState()
    let snapshot = phoneSnapshot(chatState: .limitWait, lastSeq: 37)
    host.work.projects = snapshot.projects
    host.work.projects[0].organizationID = "org"
    host.work.workspaces = snapshot.workspaces
    host.work.chats = snapshot.chats
    host.work.chats[0].account = "b"
    host.work.chats[0].agent = "custom"
    host.work.chats[0].capabilities = ["account", "limits"]
    host.work.agents = [.with { $0.agentID = "custom"; $0.kind = .claude }]
    host.work.organizations = [.with {
        $0.organizationID = "org"
        $0.accounts = ["a", "b", "c"].map { name in
            .with { $0.name = name; $0.accountID = name; $0.agent = "claude" }
        }
    }]
    return host
}

@MainActor private func a3186Ask(_ host: PhoneHost) throws -> NeedsYouAsk {
    try #require(NeedsYouValues.of(hosts: [host], facts: [:], answers: NeedsYouAnswerState(), now: Date()).asks.first)
}

@MainActor private func a3186Target(_ host: PhoneHost, _ ask: NeedsYouAsk, generation: Int = 1) -> NeedsYouLimitTarget? {
    NeedsYouLimitTarget(ask, host: host, connection: ObjectIdentifier(NSObject.self), generation: generation)
}

@MainActor @Test func a3186_onlyThePairedReadyMacCurrentClaudeOrganizationAndNoPendingAnswer() throws {
    let source = a3186Host()
    let ask = try a3186Ask(source)
    let target = try #require(a3186Target(source, ask))
    #expect(target.alternatives == ["a", "c"])
    #expect(target != a3186Target(source, ask, generation: 2))
    let invalid: [(inout PhoneHost) -> Void] = [
        { $0.record.id = "office" }, { $0.record.firstHostID = nil }, { $0.state = .disconnected },
        { $0.catchingUp = true }, { $0.work.agents[0].kind = .codex }, { $0.work.agents = [] },
        { $0.work.chats[0].capabilities = ["limits"] }, { $0.work.chats[0].state = .idle },
        { $0.work.chats[0].account = "unknown" }, { $0.work.chats[0].pendingApprovals = 1 },
        { $0.work.projects[0].organizationID = "other" }, { $0.work.workspaces[0].state = .archived },
        { $0.work.chats += $0.work.chats }, { $0.work.workspaces += $0.work.workspaces },
        { $0.work.organizations += $0.work.organizations },
    ]
    for change in invalid {
        var host = source
        change(&host)
        #expect(a3186Target(host, ask) == nil)
    }
    var shared = source
    var org = source.work.organizations[0]
    org.organizationID = "other"
    org.accounts = [org.accounts[0]]
    shared.work.organizations.append(org)
    #expect(a3186Target(shared, ask)?.alternatives == ["c"])
    shared.work.organizations[1].accounts.append(source.work.organizations[0].accounts[1])
    #expect(a3186Target(shared, ask) == nil)
}

@MainActor @Test func a3186_onlyKnownUnexpiredReadingsNeverBorrowAnotherAccountOrKind() throws {
    let host = a3186Host()
    let ask = try a3186Ask(host)
    let target = try #require(a3186Target(host, ask))
    let now = Date(timeIntervalSince1970: 1_795_000_000)
    let available = BNLimitSample.with {
        $0.account = "a"
        $0.agent = "claude"
        $0.tsMs = 1_795_000_000_000
        $0.standardWindow = "session"
        $0.usedPercent = 31
        $0.resetsAtMs = 1_795_000_060_000
    }
    func options(_ samples: [BNLimitSample], cut: Bool = false) -> [String] {
        target.options(.with { $0.samples = samples; $0.cut = cut }, now: now).map(\.id.account)
    }
    #expect(options([available]) == ["a"])
    #expect(options([]).isEmpty)
    #expect(options([available], cut: true).isEmpty)
    let invalid: [(inout BNLimitSample) -> Void] = [
        { $0.agent = "codex" }, { $0.agent = "" }, { $0.account = "b" }, { $0.account = "another" },
        { $0.standardWindow = "weekly_opus" }, { $0.clearUsedPercent() }, { $0.usedPercent = .nan },
        { $0.usedPercent = 100 }, { $0.usedPercent = -1 }, { $0.status = "rejected" },
        { $0.resetsAtMs = 0 }, { $0.resetsAtMs = 1_795_000_000_000 },
        { $0.tsMs = 0 }, { $0.tsMs = 1_795_000_001_000 },
    ]
    for change in invalid {
        var other = available
        change(&other)
        #expect(options([other]).isEmpty)
    }
    var limited = available
    limited.standardWindow = "weekly_all"
    limited.status = "limited"
    limited.clearUsedPercent()
    #expect(options([available, limited]).isEmpty)
    limited.resetsAtMs = 1_795_000_000_000
    #expect(options([available, limited]) == ["a"])
    var earlier = available
    earlier.window = "Current session"
    earlier.status = "rejected"
    #expect(options([earlier, available]).isEmpty)
    earlier.tsMs -= 1
    #expect(options([available, earlier]) == ["a"])
}

@MainActor @Test func a3186_confirmationRechecksIdentityAndWaitsForTheActualSwitchBeforeRetrying() throws {
    let host = a3186Host()
    let ask = try a3186Ask(host)
    let target = try #require(a3186Target(host, ask))
    let choice = NeedsYouLimitChoice(target: target, account: "a")
    #expect(choice.explanation.contains(ChatAccounts.confirmText(from: "b", to: "a")))
    for cost in ChatAccounts.costs { #expect(choice.explanation.contains(cost)) }
    #expect(choice.explanation.contains("retry"))
    var next = target
    next.chat.account = "a"
    next.chat.lastSeq += 2
    var action = NeedsYouLimitAction.idle
    action.observe(target)
    #expect(action == .idle)
    action.confirm(choice, current: target)
    action.confirm(.init(target: target, account: "c"), current: target)
    #expect(action == .update(choice))
    action.observe(next)
    #expect(action == .update(choice))
    for answer in [target.chat, next.chat] {
        action = .wait(choice, answer)
        action.observe(target)
        #expect(action == .wait(choice, answer))
        action.observe(next)
        #expect(action == .retry(next))
        action.confirm(choice, current: target)
        #expect(action == .retry(next))
    }
    next.chat.resetsAtMs = 1_795_000_020_000
    action = .wait(choice, target.chat)
    action.observe(next)
    #expect(action == .invalid)
    next.chat.continuesAtMs = 1_795_000_060_000
    action = .wait(choice, target.chat)
    action.observe(next)
    #expect(action == .idle)
    #expect(next.alternatives.isEmpty)
}

@MainActor @Test func a3186_staleOrOfflineActionsNeverStartAnotherTurn() throws {
    let host = a3186Host()
    let ask = try a3186Ask(host)
    let target = try #require(a3186Target(host, ask))
    let pick = NeedsYouLimitChoice(target: target, account: "a")
    let changes: [(inout PhoneHost) -> Void] = [
        { $0.record.firstHostID = "re-paired" }, { $0.record.deviceID = "other" }, { $0.state = .disconnected },
        { $0.work.workspaces[0].branch = "changed" }, { $0.work.chats[0].lastSeq += 1 },
        { $0.work.chats[0].continuesAtMs = 1_795_000_060_000 }, { $0.work.chats[0].state = .idle },
        { $0.work.chats[0].pendingApprovals = 2 }, { $0.work.chats[0].title = "Renamed" },
        { $0.work.chats[0].account = "c"; $0.work.chats[0].lastSeq += 2 },
    ]
    for change in changes {
        var other = host
        change(&other)
        let current = a3186Target(other, ask)
        var action = NeedsYouLimitAction.idle
        action.confirm(pick, current: current)
        #expect(action == .invalid)
        action = .wait(pick, target.chat)
        action.observe(current)
        #expect(action == .invalid)
    }
}

@MainActor @Test func a3186_stoppedExplainsOnlyTheCurrentAccountsResetAndPreservesApprovals() throws {
    var host = a3186Host()
    let now = Date(timeIntervalSince1970: 1_795_000_000)
    var chat = try #require(try a3186Ask(host).stoppedAtLimit)
    #expect(NeedsYouLimitCard.explanation(chat, now: now).contains("Account b is at its limit. The time of its reset is not known."))
    chat.resetsAtMs = 1_795_000_060_000
    chat.continuesAtMs = 1_795_000_120_000
    let reason = NeedsYouLimitCard.explanation(chat, now: now)
    #expect(reason.contains("It resets at"))
    #expect(reason.contains("Automatically restart at"))
    host.work.chats[0].pendingApprovals = 1
    let ask = try a3186Ask(host)
    #expect(ask.stoppedAtLimit == nil)
    #expect(NeedsYouCommandTarget(ask, on: host, connection: ObjectIdentifier(NSObject.self)) != nil)
}

private struct A3186Dialer: TransportDialer {
    let host: PhoneTestHost
    let endpoint: URL?

    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return A3186Transport(inner: PhoneTestTransport(host: host, dial: dial, wire: wire))
    }
}

/// Keep the paired test host and its command history. Supply the two typed
/// replies the stock test transport answers only with "done".
private struct A3186Transport: Transport {
    let inner: PhoneTestTransport

    func send(_ frame: Data) async throws {
        if case .message(let message) = try FrameCodec.decodeFromClient(frame),
            case .command(let command)? = message.body {
            var reply = BNHostMessage()
            reply.commandResult.commandID = command.commandID
            switch command.body {
            case .limitHistory(let history):
                reply.commandResult.limitSamples.samples = [.with {
                    $0.account = "a"
                    $0.agent = "claude"
                    $0.standardWindow = "session"
                    $0.usedPercent = 54
                    $0.tsMs = history.toMs
                    $0.resetsAtMs = history.toMs + 60_000
                }]
            case .updateChat:
                reply.commandResult.chat = await inner.host.snapshot.chats[0]
            default:
                return try await inner.send(frame)
            }
            _ = try await inner.host.answer(inner.dial, message)
            await inner.wire.push(try FrameCodec.encode(reply))
        } else {
            try await inner.send(frame)
        }
    }

    func receive() async throws -> Data? { try await inner.receive() }
    func close() async { await inner.close() }
}

@MainActor @Test func a3186_pairedPhoneExplicitlyUpdatesThenRetriesTheStoppedTurnOnTheSelectedMac() async throws {
    let host = PhoneTestHost()
    let work = a3186Host().work
    var snapshot = phoneSnapshot()
    snapshot.projects = work.projects
    snapshot.chats = work.chats
    snapshot.agents = work.agents
    snapshot.organizations = work.organizations
    await host.set(snapshot: snapshot)
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(id: "home", host: host, keys: keys)
    try folder.records.save([record])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { A3186Dialer(host: host, endpoint: $0) }, hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    await phoneEventually("paired host") { PhoneUsageSource.live(recordID: "home", model: model, home: true) != nil }
    let ask = try a3186Ask(try #require(model.hosts.first))
    let target = try #require(model.limitTarget(ask))
    let options = try await model.limitOptions(ask, target: target)
    #expect(options.map(\.id.account) == ["a"])
    let pick = NeedsYouLimitChoice(target: target, account: "a")
    var action = NeedsYouLimitAction.idle
    func commands() async -> [String] {
        await host.commands.compactMap {
            switch $0 {
            case .limitHistory: "read"
            case .updateChat(let update): "switch \(update.chatID) \(update.account)"
            case .retryChat(let retry): "retry \(retry.chatID)"
            case .sendPrompt: "prompt"
            default: nil
            }
        }
    }
    #expect(await commands() == ["read"])
    action.confirm(pick, current: model.limitTarget(ask))
    guard case .update(let change) = action else { throw PhoneTestFailure("Expected confirmation") }
    let reply = try await model.changeLimitAccount(ask, choice: change)
    action = .wait(change, try #require(reply))
    action.observe(model.limitTarget(ask))
    #expect(await commands() == ["read", "read", "switch chat-1 a"])
    var switched = target.chat
    switched.account = "a"
    switched.lastSeq += 2
    try await host.pushHostEvent(.with { $0.chatUpserted = switched })
    await phoneEventually("change published") { model.limitTarget(ask)?.chat == switched }
    action.observe(model.limitTarget(ask))
    guard case .retry(let expected) = action else { throw PhoneTestFailure("Expected one retry") }
    #expect(try await model.retryLimit(ask, target: expected))
    await model.stop()
    #expect(try await model.retryLimit(ask, target: expected) == false)
    #expect(try await model.changeLimitAccount(ask, choice: change) == nil)
    #expect(await commands() == ["read", "read", "switch chat-1 a", "retry chat-1"])
}

#if os(macOS)
import AppKit

@MainActor private final class A3186Opened {
    var chat: NeedsYouAsk?
}

@MainActor @Test func a3186_offlineOpenChatKeepsTheOriginalDeepLinkAndLargeText() throws {
    let host = a3186Host()
    let values = NeedsYouValues.of(hosts: [host], facts: [:], answers: NeedsYouAnswerState(), now: Date())
    let opened = A3186Opened()
    var actions = NeedsYouActions.none
    actions.openChat = { opened.chat = $0 }
    let screen = NeedsYouScreen(values: values, actions: actions)
    let (window, view) = PhoneSnapshot.laidOutView(of: screen, dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { withExtendedLifetime(window) {} }
    let nodes = a3012Nodes(view)
    #expect(nodes.contains { $0.id == "needsYou.limit.reason" })
    #expect(!nodes.contains { $0.id == "needsYou.limit.continue" })
    #expect(nodes.first { $0.id == "needsYou.limit.open" }?.press() == true)
    #expect(opened.chat == values.asks.first)
}
#endif
