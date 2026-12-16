import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Observable private final class A4262Visit {
    let mac = PhoneMachineRow(recordID: "mac", machine: .home, address: "home", link: .connected)
    var work = WorkState()
    var now = Date(timeIntervalSince1970: 1_794_493_380)
    var clock = true
    var watching: String?
    var visible = true
    var connected = true
    var reads = 0

    init() {
        let project = BastionID.make()
        let id = BastionID.make()
        let end = PhoneUsageRange(.today, now: now, timeZone: .gmt).toMs
        work.projects = [.with {
            $0.projectID = project
            $0.name = "Maps"
            $0.createdMs = 1
            $0.kind = .git
        }]
        work.workspaces = [.with {
            $0.workspaceID = id
            $0.projectID = project
            $0.createdMs = 2
            $0.name = "Street names"
            $0.state = .ready
        }]
        var chat = BNChat()
        chat.chatID = BastionID.make()
        chat.workspaceID = id
        chat.state = .running
        chat.createdMs = 3
        chat.lastSeq = 10
        chat.activeMs = end - 1
        chat.turnStartedMs = end - 2
        work.chats = [chat]
        chat.chatID = BastionID.make()
        chat.state = .idle
        chat.clearTurnStartedMs()
        chat.lastTurn = .with { $0.status = .failed; $0.seq = 9; $0.completedMs = end - 1 }
        chat.failureSetAside = false
        work.chats.append(chat)
    }

    private func spend() -> BNUsageReport {
        reads += 1
        return .with { report in
            report.rows = [.with {
                $0.keys = [work.workspaces[0].workspaceID]
                $0.turns = 2
                $0.costReportedUsd = 5
                $0.inputNew.value = 600
                $0.inputNew.reported = 2
            }]
            report.priceCoverage = [.with { $0.key = work.workspaces[0].workspaceID; $0.rows = 2; $0.reported = 2 }]
        }
    }

    var source: PhoneUsageSource {
        let id = PhoneToolActivity.Identity(recordID: mac.id, hostID: "paired", connection: ObjectIdentifier(self),
                                            generation: 1)
        let link = PhoneMachineLink.ID(source: id, commandGeneration: 1, device: "phone", epoch: 1)
        let turns = PhoneWorkspaceTurnsSource(
            link: link, projects: work.projects,
            current: { row in
                guard self.connected, row.id == self.mac.id else { return nil }
                return (self.work, self.now)
            },
            turns: { _ in Issue.record("Unexpected turn read"); throw CancellationError() },
            calls: { _ in Issue.record("Unexpected calls read"); throw CancellationError() },
            preview: { _ in Issue.record("Unexpected preview read"); throw CancellationError() },
            turnClock: {
                guard self.clock else { return nil }
                let host = PhoneModel.HostClock(recordID: self.mac.id, offset: self.now.timeIntervalSinceNow + 1)
                return PhoneModel.TurnClock(host: host, watched: self.watching)
            })
        return PhoneUsageSource(
            connectionID: id.connection, now: now, workspaces: work.workspaces,
            limits: { _ in .init() }, tokens: { _ in await self.spend() },
            models: .init(id: .init(machine: id, epoch: link.epoch), current: { true },
                          query: { _ in Issue.record("Unexpected model query"); return .init() }), turns: turns)
    }
}

@MainActor @Test func a4262_activityNeedsTheOriginalProjectWorkspaceReportAndCurrentClock() throws {
    let visit = A4262Visit()
    let source = visit.source
    let range = PhoneUsageRange(.today, now: visit.now, timeZone: .gmt)
    let request = PhoneModelSpendSource.Request(attempt: UUID(), id: try #require(source.models?.id), period: .today,
                                                range: range, zone: .gmt)
    let space = visit.work.workspaces[0]
    let id = space.workspaceID
    let rows = PhoneWorkspaceTurns(source: try #require(source.turns), request: request, workspaces: [id: space],
                                   selected: { visit.visible ? visit.mac : nil })
    func signal() -> WorkspaceUsageActivity? { rows.activity(names: [id: space.label])[id] }
    #expect(signal()?.running == 1 && signal()?.failed == 1)
    #expect(rows.activity(names: [:]).isEmpty)
    #expect(rows.activity(names: [id: "Other"]).isEmpty)
    let original = visit.work
    visit.work.projects[0].createdMs += 1
    #expect(signal() == nil)
    visit.work = original
    visit.work.workspaces[0].createdMs += 1
    #expect(signal() == nil)
    visit.work = original
    visit.work.chats[0].pendingApprovals = 1
    #expect(signal()?.running == 0 && signal()?.failed == 1)
    visit.work.chats[1].failureSetAside = true
    #expect(signal() == nil)
    visit.work = original
    visit.watching = original.chats[0].chatID
    #expect(signal()?.running == 0 && signal()?.failed == 1)
    visit.watching = nil
    visit.connected = false
    #expect(signal() == nil)
    visit.connected = true
    visit.visible = false
    #expect(signal() == nil)
    visit.visible = true
    visit.clock = false
    #expect(signal() == nil)
    visit.clock = true
    #expect(signal()?.running == 1)
    visit.now = Calendar.current.date(byAdding: .day, value: 1, to: visit.now) ?? .distantFuture
    #expect(signal() == nil && visit.reads == 0)
}

#if os(macOS)
import AppKit

@MainActor @Test func a4262_bothMeasuresSeparateLiveChatSignalsFromReportedTotalsWithoutReadingTurns() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let visit = A4262Visit()
    let sheet = PhoneUsageSheet(machines: [visit.mac], source: { _ in visit.source },
                                changes: (model: setup.model, visible: { visit.visible }))
        .environment(\.timeZone, .gmt)
        .environment(\.scenePhase, .active)
        .frame(width: 320, height: 1700)
    let (window, root) = PhoneSnapshot.laidOutView(of: sheet, dynamicTypeSize: .large)
    defer { window.orderOut(nil) }
    func node(_ id: String) -> A3012Node? {
        root.layoutSubtreeIfNeeded()
        return a3012Nodes(root).first { $0.id == "usage.workspace." + id }
    }
    func row() -> String { node("row.0")?.object.accessibilityLabel?() ?? "" }
    func live() -> Bool {
        guard let header = node("header")?.object else { return false }
        if header.accessibilityLabel?()?.contains("Live activity") == true { return true }
        let value = NSSelectorFromString("accessibilityValue")
        guard let object = header as? NSObject, object.responds(to: value) else { return false }
        let text = object.perform(value)?.takeUnretainedValue() as? String
        return text?.contains("Live activity") == true
    }
    await phoneEventually("workspace report") { node("explore") != nil }
    #expect(!live())
    try #require(node("explore")?.press() == true)
    await phoneEventually("live workspace cost and current failures") {
        live() && row().contains("Street names, $5.00, 1 chat running now, Latest turn failed in 1 chat")
    }
    #expect(node("details") == nil)
    try #require(node("tokens")?.press() == true)
    await phoneEventually("current activity with historical tokens") {
        live() && row().contains("Street names, 600, 1 chat running now, Latest turn failed in 1 chat")
    }
    visit.watching = visit.work.chats[0].chatID
    await phoneEventually("the behind chat is no longer live") {
        !live() && row() == "Street names, 600, Latest turn failed in 1 chat"
    }
    visit.clock = false
    await phoneEventually("missing clock only retires the signals") { !live() && row() == "Street names, 600" }
    visit.watching = nil
    visit.clock = true
    await phoneEventually("the host is verified again") { live() && row().contains("running now") }
    visit.work.workspaces[0].createdMs += 1
    await phoneEventually("the replacement cannot borrow the activity") { !live() && row() == "Unknown workspace, 600" }
    #expect(visit.reads == 1 && node("details") == nil)
}
#endif
