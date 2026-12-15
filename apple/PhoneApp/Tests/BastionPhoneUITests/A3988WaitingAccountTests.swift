import Foundation
import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3988_phoneUsesTheSelectedMacAndRetiresWindowNamesWhenTheReportChanges() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let record = setup.record
    let model = setup.model
    let stamp = UInt64(Date().timeIntervalSince1970 * 1000)
    let owner = BNOrganization.with {
        $0.organizationID = BastionID.make()
        $0.name = "Studio"
        $0.accounts = [.with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = "Work" }]
    }
    var snapshot = phoneSnapshot(workspace: BastionID.make(), chat: BastionID.make(), chatState: .limitWait, lastSeq: 2)
    snapshot.organizations = [owner]
    snapshot.projects[0].projectID = BastionID.make()
    snapshot.projects[0].organizationID = owner.organizationID
    snapshot.projects[0].kind = .git
    snapshot.workspaces[0].projectID = snapshot.projects[0].projectID
    snapshot.chats[0].agent = "claude"
    snapshot.chats[0].account = "Work"
    snapshot.chats[0].resetsAtMs = stamp + 3_600_000
    snapshot.chats[0].continuesAtMs = stamp + 3_660_000
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("one waiting chat") {
        guard let host = model.hosts.first else { return false }
        return host.state == .ready && !host.catchingUp && host.work.chats.count == 1
    }
    let row = PhoneMachineRow(recordID: record.id, machine: PhoneRoot.machine(of: record),
                              address: PairingAddress.text(of: record.endpoint), link: .connected)
    let source = try #require(PhoneUsageSource.live(recordID: record.id, model: model))
    let waits = try #require(source.waiting)
    let rows = try #require(waits())
    let point = BNLimitSample.with {
        $0.agent = "claude"; $0.account = "Work"; $0.standardWindow = "session"
        $0.tsMs = stamp - 1000; $0.resetsAtMs = stamp + 3_600_000; $0.usedPercent = 100
    }
    var report = PhoneUsageReport()
    report.limitOwners = source.organizations
    report.limitSource = source.models?.id
    report.historyRevision = UUID()
    report.read(.with { $0.samples = [point] }, now: source.now)
    func summary(_ report: PhoneUsageReport?, _ selected: PhoneMachineRow) -> String? {
        PhoneUsageWarning.waitingAccounts(rows, on: source, selected: selected, report: report,
                                         zone: .gmt, locale: .init(identifier: "en_US"))
    }
    let fallback = try #require(summary(nil, row))
    #expect(fallback.contains("Claude Code · Work · 1 chat · Reset"))
    let text = try #require(summary(report, row))
    #expect(text.contains("Session resets") && text.contains("1 automatic restart scheduled"))
    var replacement = row
    replacement.recordID = "another"
    #expect(summary(report, replacement) == nil)
    var cut = report
    cut.limitsCut = true
    #expect(summary(cut, row) == fallback)
    var stale = report
    stale.limitOwners?[0].accounts[0].accountID = BastionID.make()
    #expect(summary(stale, row) == fallback)
    stale = report
    stale.limitSource = nil
    #expect(summary(stale, row) == fallback)
    var tie = point
    tie.usedPercent = 12
    stale = report
    stale.read(.with { $0.samples = [point, tie] }, now: source.now)
    #expect(summary(stale, row) == fallback)
    #if os(macOS)
    let list = PhoneUsageWaitList(now: source.now, accountSummary: { current in
        PhoneUsageWarning.waitingAccounts(current, on: source, selected: row, report: report, zone: .gmt, locale: .current)
    }, current: { waits() })
    let (window, view) = PhoneSnapshot.laidOutView(of: list.frame(width: 320), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    await phoneEventually("the large-text account summary leaves the existing switch available") {
        view.layoutSubtreeIfNeeded()
        let nodes = a3012Nodes(view)
        return nodes.contains { $0.id == "usage.wait.accounts" } && nodes.contains { $0.id == "usage.wait.toggle" }
    }
    #endif
    var ended = snapshot.chats[0]
    ended.state = .idle
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = ended })
    await phoneEventually("the wait ended") { waits()?.isEmpty == true }
    #expect(summary(report, row) == nil)
    model.modelListsConnection[record.id, default: 0] += 1
    #expect(summary(report, row) == nil)
    let reads = await setup.host.commands.filter {
        switch $0 {
        case .limitHistory, .usageQuery, .checkedChatAction, .updateOrganization, .updateChat, .retryChat: true
        default: false
        }
    }
    #expect(reads.isEmpty)
}
