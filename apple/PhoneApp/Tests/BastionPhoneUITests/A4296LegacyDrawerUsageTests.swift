import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private func report4296(_ usage: PhoneDrawerUsage, provider: String = "claude", alias: String = "Réserve") -> PhoneUsageReport {
    let now = usage.source.now
    let range = PhoneUsageRange(.today, now: now, timeZone: .current)
    var report = PhoneUsageReport(limitOwners: usage.source.organizations, limitSource: usage.source.homeLimits?.id)
    report.read(.with { history in
        history.samples = [.with {
            $0.agent = provider
            $0.account = alias
            $0.standardWindow = "session"
            $0.usedPercent = 34
            $0.tsMs = range.toMs - 1
            $0.resetsAtMs = range.toMs + 60_000
        }]
    }, now: now, range: range)
    return report
}

@MainActor @Test func a4296_onlyTheVerifiedActiveLegacyAliasCanSupplyTheDrawerAndProject() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let record = setup.record.id
    let chat = BastionID.make()
    let owner = BNOrganization.with {
        $0.organizationID = BastionID.make()
        $0.name = "Studio"
        $0.createdMs = 1
        $0.accounts = [
            .with { $0.accountID = BastionID.make(); $0.agent = "codex"; $0.name = "Réserve" },
            .with { $0.accountID = BastionID.make(); $0.name = "Réserve" }
        ]
    }
    var snapshot = phoneSnapshot(chat: chat)
    snapshot.organizations = [owner]
    snapshot.projects[0].kind = .git
    snapshot.projects[0].organizationID = owner.organizationID
    snapshot.chats[0].account = "Réserve"
    var session = phoneSession(chat: chat)
    session.chat = snapshot.chats[0]
    await setup.host.set(session: session, for: chat)
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    func full() -> PhoneDrawerUsage? { PhoneDrawerUsage(shown: true, model: model) }
    await phoneEventually("standby Codex account") { full()?.id.window.kind == "codex" }
    model.watchChat(chat, on: record)
    await phoneEventually("active legacy Claude account") { full()?.id.window.kind == "claude" }
    let drawer = try #require(full())
    let values = PhoneDrawerValues(
        rows: PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date()),
        place: .workspace(recordID: record, workspaceID: snapshot.workspaces[0].workspaceID, chatID: chat),
        groupHosts: PhoneDrawerGroups.live(model))
    let projects = PhoneRailProject.list(values, hosts: model.hosts)
    let selected = try #require(projects.first { $0.selected })
    func project() -> PhoneDrawerUsage? { PhoneDrawerUsage(project: selected, model: model) }
    let rail = try #require(project())
    let report = report4296(drawer)
    for usage in [drawer, rail] {
        #expect(usage.id.accountID == owner.accounts[1].accountID)
        #expect(usage.id.window.kind == "claude" && usage.id.window.account == "Réserve")
        #expect(usage.reading(report, now: Date())?.used == 0.34)
        #expect(usage.reading(report4296(usage, provider: "codex"), now: Date()) == nil)
        #expect(usage.reading(report4296(usage, alias: "Re\u{301}serve"), now: Date()) == nil)
    }

    var collision = owner
    collision.accounts.append(.with { $0.accountID = BastionID.make(); $0.agent = "claude"; $0.name = "RÉSERVE" })
    var missing = owner
    missing.accounts[1].accountID = ""
    var repeated = owner
    repeated.accounts[1].accountID = owner.accounts[0].accountID
    var unsupported = owner
    unsupported.accounts[1].agent = "other"
    for changed in [collision, missing, repeated, unsupported] {
        try await setup.host.pushHostEvent(.with { $0.organizationUpserted = changed })
        await phoneEventually("account changed") { model.hosts.first?.work.organizations == [changed] }
        #expect(full()?.id.window.kind != "claude" && project() == nil)
        #expect(drawer.reading(report, now: Date()) == nil && rail.reading(report, now: Date()) == nil)
    }
    try await setup.host.pushHostEvent(.with { $0.organizationUpserted = owner })
    await phoneEventually("original account restored") { project()?.id.window.kind == "claude" }
    let restored = try #require(project())
    #expect(restored.source.organizations == [owner])
    model.modelListsConnection[record, default: 0] += 1
    #expect(project() == nil && restored.reading(report, now: Date()) == nil)
    #expect(full()?.reading(report, now: Date()) == nil)
    let commands = await setup.host.commands
    #expect(!commands.contains {
        switch $0 {
        case .limitHistory, .usageQuery, .updateOrganization, .updateChat, .setAccountChange, .preferClaudeAccount: true
        default: false
        }
    })
}
