import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI
#if os(macOS)
import AppKit
#endif

@MainActor private final class A4341Visit {
    var selected = true

    func close(_ answer: RecentTurnHistory) -> RecentTurnHistory {
        selected = false
        return answer
    }
}

@MainActor @Test func a4341_onlyAnExplicitCheckForTheSelectedBackgroundAgentCanRead() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    var snapshot = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make(), lastSeq: 9)
    snapshot.projects[0].kind = .git
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].createdMs = 2
    snapshot.agents = AgentSamples.agents
    snapshot.chats[0].agent = "claude"
    snapshot.chats[0].createdMs = 3
    var child = snapshot.chats[0]
    child.parentChatID = child.chatID
    child.chatID = BastionID.make()
    child.createdMs = 4
    snapshot.chats.append(child)
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("published agents") {
        model.hosts.first?.work.chats.count == 2 && model.hosts.first?.catchingUp == false
    }
    let watches = await setup.host.subscribes
    let controls = PhoneAgentControls(model)
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date())
    let home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [])
    let details = controls.details(in: home)
    let row = try #require(rows.first)
    let agent = try #require(details.agents(row).first { $0.chat.id == child.chatID })
    let family = try #require(PhoneAgentFamily(agent.target, in: details))
    let visit = A4341Visit()
    let access = try #require(controls.toolAccess(family.id, in: home) { visit.selected })
    let source = try #require(controls.recordedTurns(access))
    let target = try #require(source.recentTarget())
    let clock = try #require(source.turnClock())
    let expected = try #require(RecentTurnHistory.target(child))
    func reads() async -> [BNReadRecentTurns] {
        await setup.host.commands.compactMap { if case .readRecentTurns(let query) = $0 { query } else { nil } }
    }

    #if os(macOS)
    for details in [true, false] {
        let buttons = PhoneAgentRecentCalls(source: source, target: target, inAgentDetails: details)
            .frame(width: PhoneTheme.Drawer.width).environment(\.scenePhase, .active)
        let (window, root) = PhoneSnapshot.laidOutView(of: buttons, dynamicTypeSize: PhoneTheme.largestTextSize)
        defer { window.orderOut(nil) }
        let ids = a3012Nodes(root).compactMap(\.id)
        #expect(ids.contains("inspect.recent"))
        #expect(ids.contains("inspect.reply") == details)
        #expect(ids.contains("inspect.history") == details)
    }
    #endif

    var held = source
    held.historyHeld = { true }
    #expect(await held.recentTurns(target, clock: clock) { true } == nil)
    let stale = PhoneModel.HostClock(recordID: clock.recordID, offset: clock.offset + 1)
    #expect(await source.recentTurns(target, clock: stale) { true } == nil)
    #expect(await source.recentTurns(target, clock: clock) { false } == nil)
    #expect(await reads().isEmpty)

    let result = await source.recentTurns(target, clock: clock) { true }
    guard case .failure(let issue) = result else { Issue.record("Expected an unavailable command"); return }
    #expect(issue.message == "This Mac couldn’t provide the recorded turns.")
    #expect(await reads() == [expected])
    #expect(model.chat == nil)
    #expect(await setup.host.subscribes == watches)

    var delayed = source
    let page = try #require(RecentTurnHistory(.with { $0.target = expected; $0.firstSeq = 1 }, target: expected))
    delayed.turnQuery = { _ in await visit.close(page) }
    #expect(await delayed.recentTurns(target, clock: clock) { true } == nil)
    #expect(!visit.selected)
    visit.selected = true

    child.lastSeq += 1
    child.pendingApprovals = 1
    child.state = .requiresAction
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = child })
    await phoneEventually("approval published") { source.recentTarget()?.chat.pendingApprovals == 1 }
    let pending = try #require(source.recentTarget())
    #expect(await source.recentTurns(target, clock: clock) { true } == nil)
    #expect(await source.recentTurns(pending, clock: clock) { true } == nil)
    model.modelListsConnection[setup.record.id, default: 0] += 1
    #expect(source.turnClock() == nil && source.recentTarget() == nil)
    #expect(await reads() == [expected])
    #expect(await setup.answers().isEmpty)
}

#if os(macOS)
@MainActor @Test func a4341_narrowHistoryConvertsBothTimesAndDistinguishesZeroFromMissing() throws {
    var chat = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make(), lastSeq: 9).chats[0]
    chat.createdMs = 1
    let target = try #require(RecentTurnHistory.target(chat))
    let local = Date(timeIntervalSince1970: 100)
    let clock = try #require(PhoneModel.HostClock.verified("mac", hostTimeMs: 125_000, now: local))
    var turn = BNRecordedTurn()
    turn.startedSeq = 3
    turn.startedMs = 125_000
    turn.outcome.seq = 5
    turn.outcome.completedMs = 190_000
    turn.outcome.status = .failed
    var zero = turn
    zero.outcome.durationMs = 0

    for turns: [BNRecordedTurn] in [[], [turn], [zero]] {
        var page = BNRecentTurns()
        page.target = target
        page.firstSeq = turns.isEmpty ? 1 : 2
        page.turns = turns
        let report = try #require(RecentTurnHistory(page, target: target))
        let view = PhoneAgentTurnHistory(report: report, clock: clock, close: {})
            .frame(width: PhoneTheme.Drawer.width).environment(\.timeZone, .current)
        let (window, root) = PhoneSnapshot.laidOutView(of: view, dynamicTypeSize: PhoneTheme.largestTextSize)
        defer { window.orderOut(nil) }
        let items = a3012Nodes(root)
        guard let item = turns.first else {
            #expect(items.contains { $0.id == "inspect.history.empty" })
            #expect(!items.contains { $0.id == "inspect.history.clipped" })
            continue
        }
        #expect(items.contains { $0.id == "inspect.history.clipped" })
        #expect(items.contains { $0.id == "inspect.history.done" })
        let row = try #require(items.first { $0.id == "inspect.history.turn" })
        let line: String? = row.object.accessibilityLabel?() ?? nil
        let label = try #require(line)
        #expect(label.contains("Failed"))
        #expect(label.contains("Started " + local.formatted(date: .abbreviated, time: .standard)))
        #expect(label.contains("Ended " + local.addingTimeInterval(65).formatted(date: .abbreviated, time: .standard)))
        #expect(label.contains("Elapsed 1m 5s including waits"))
        #expect(label.contains(item.outcome.hasDurationMs ? "Reported 0s" : "Duration not reported"))
    }
}
#endif
