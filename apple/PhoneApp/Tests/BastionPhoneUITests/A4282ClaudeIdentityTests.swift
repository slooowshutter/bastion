import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

private let composed4282 = "Caf\u{e9}"
private let decomposed4282 = "Cafe\u{301}"

private func work4282() -> WorkState {
    var work = WorkState()
    let id = composed4282
    work.chats = [.with { $0.chatID = id; $0.workspaceID = id; $0.account = id; $0.agent = id }]
    work.workspaces = [.with { $0.workspaceID = id; $0.projectID = id }]
    work.projects = [.with { $0.projectID = id; $0.organizationID = id }]
    work.agents = [.with { $0.agentID = id; $0.kind = .claude }]
    work.organizations = [.with {
        $0.organizationID = id
        $0.name = "Studio"
        $0.accounts = [
            .with { $0.accountID = "main"; $0.name = id; $0.agent = "claude" },
            .with { $0.accountID = "other"; $0.name = id; $0.agent = "codex" },
        ]
    }]
    return work
}

@Test func a4282_everyLinkMustBeUniqueAndMatchTheWireSpelling() {
    let work = work4282()
    let id = composed4282, other = decomposed4282
    #expect(id == other && !id.utf8.elementsEqual(other.utf8))
    #expect(PhoneUsageSource.activeClaude(in: work, chatID: id) == id)
    #expect(PhoneUsageSource.activeClaude(in: work, chatID: other) == nil)
    let changes: [(inout WorkState) -> Void] = [
        { $0.chats.append(work.chats[0]) },
        { $0.workspaces.append(work.workspaces[0]) },
        { $0.projects.append(work.projects[0]) },
        { $0.agents.append(work.agents[0]) },
        { $0.organizations.append(.with { $0.organizationID = id }) },
        { $0.chats[0].workspaceID = other },
        { $0.workspaces[0].projectID = other },
        { $0.projects[0].organizationID = other },
        { $0.chats[0].agent = other },
        { $0.chats[0].account = other },
        { $0.agents.append(.with { $0.agentID = other; $0.kind = .codex }) },
        { $0.agents[0].modelProvider = .init() },
        { $0.agents.removeAll() },
        { $0.organizations[0].accounts[1].accountID = "main" },
        { $0.organizations[0].accounts.append(.with { $0.name = other; $0.agent = "claude" }) },
        { $0.organizations[0].accounts.append(.with { $0.name = id.uppercased(); $0.agent = "claude" }) },
        { $0.organizations.append(.with { $0.organizationID = "another"; $0.accounts = [work.organizations[0].accounts[0]] }) },
    ]
    for (index, change) in changes.enumerated() {
        var changed = work
        change(&changed)
        #expect(PhoneUsageSource.activeClaude(in: changed, chatID: id) == nil, "Change \(index)")
    }
}

@Test func a4282_builtinClaudeAcceptsLegacyRowsButRespectsRegisteredProviders() {
    var work = work4282()
    work.agents = []
    work.organizations[0].accounts[0].agent = ""
    work.organizations[0].accounts[0].accountID = ""
    for id in ["", AgentKinds.claude.builtInID] {
        work.chats[0].agent = id
        #expect(PhoneUsageSource.activeClaude(in: work, chatID: composed4282) == composed4282)
    }
    work.agents = [.with { $0.agentID = AgentKinds.claude.builtInID; $0.kind = .claude; $0.modelProvider = .init() }]
    #expect(PhoneUsageSource.activeClaude(in: work, chatID: composed4282) == nil)
}

@MainActor @Test func a4282_switchingMacsAndChoosingTheSoleAccountNeverReusesAnotherAlias() throws {
    let work = work4282()
    let id = composed4282, other = decomposed4282
    let now = Date(), reset = now.addingTimeInterval(3600)
    var report = PhoneUsageReport()
    report.limits = [
        .init(id: .init(kind: "claude", account: id, name: "session"), percent: 21, reset: reset, expired: false),
        .init(id: .init(kind: "claude", account: other, name: "weekly_all"), percent: 38, reset: reset, expired: false),
    ]
    let rows = PhoneHomeUsageAccount.rows(report, organizations: work.organizations)
    let row = try #require(rows.first)
    #expect(row.windows(first: .week).map(\.percent) == [21])
    #expect(row.matchedAllowance(for: "weekly_all", now: now) == nil)
    let settings = PhoneHomeUsageAccount.claudeRows(report, organizations: work.organizations)
    #expect(settings.first?.windows.map(\.percent) == [21, nil])

    let marker = NSObject()
    let connection = ObjectIdentifier(marker)
    var host = PhoneUsageSource(now: now, organizations: work.organizations,
                                limits: { _ in Issue.record("Unexpected limits request"); return .init() },
                                tokens: { _ in Issue.record("Unexpected tokens request"); return .init() })
    func selected() -> PhoneUsageReport.Window? { PhoneHomeUsageAccount.highlightedSession(rows, host: host) }
    #expect(selected() == report.limits.first?.id)
    #expect(host.activeClaude == nil && host.organizations == work.organizations)
    host.activeClaude = other
    #expect(selected() == nil)
    host.activeClaude = id
    #expect(selected() == report.limits.first?.id)
    host.connectionID = connection
    let source = PhoneModelSpendSource.ID(
        machine: .init(recordID: id, hostID: "mac", connection: connection, generation: 1, epoch: 1), epoch: 1)
    host.homeLimits = (source, { true })
    #expect(host.currentLimits(on: id))
    #expect(!host.currentLimits(on: other))
    #expect(!host.currentLimits(on: "second"))
    host.organizations[0].accounts[0].name = other
    #expect(selected() == nil)
    host.organizations = work.organizations
    report.limits[0].point = LimitPoint(tsMs: 1, account: other, window: "session", usedPercent: 21, kind: "claude")
    let replaced = PhoneHomeUsageAccount.rows(report, organizations: work.organizations)
    #expect(PhoneHomeUsageAccount.highlightedSession(replaced, host: host) == nil)
}
