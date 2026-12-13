import Foundation
import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private let a3179Now = Date(timeIntervalSince1970: 1_795_000_000)
private let a3179Org = BNOrganization.with {
    $0.organizationID = "org"
    $0.name = "Studio"
    $0.accounts = [
        .with { $0.agent = "claude"; $0.name = "one" },
        .with { $0.agent = "claude"; $0.name = "two" },
        .with { $0.agent = "codex"; $0.name = "one" },
    ]
}

private func a3179History() -> BNLimitSamples {
    var sample = BNLimitSample()
    sample.agent = "claude"
    sample.account = "one"
    sample.standardWindow = "session"
    sample.usedPercent = 0
    sample.resetsAtMs = 1_795_000_060_000
    var history = BNLimitSamples()
    history.samples.append(sample)
    sample.standardWindow = "weekly_all"
    sample.usedPercent = 91
    history.samples.append(sample)
    sample.agent = "codex"
    sample.usedPercent = 37
    history.samples.append(sample)
    sample.agent = "claude"
    sample.account = "two"
    sample.standardWindow = "weekly_opus"
    history.samples.append(sample)
    return history
}

@MainActor @Test func a3179_bothWindowsFollowOneChoiceWithoutFillingMissingOrExpiredData() throws {
    var report = PhoneUsageReport()
    report.read(a3179History(), now: a3179Now)
    let accounts = PhoneHomeUsageAccount.claudeRows(report, organizations: [a3179Org])
    #expect(accounts.map(\.title) == ["one", "two"])
    #expect(accounts.allSatisfy { $0.organization == "Studio" })
    for account in accounts {
        #expect(account.windows(first: .five).map(\.id.name) == ["session", "weekly_all"])
        #expect(account.windows(first: .week).map(\.id.name) == ["weekly_all", "session"])
    }
    let one = try #require(accounts.first)
    #expect(one.windows(first: .week).map(\.percent) == [91, 0])
    let two = try #require(accounts.last)
    #expect(two.windows.allSatisfy { $0.percent == nil && $0.reset == nil })
    let limit = try #require(one.windows.first)
    let reset = try #require(limit.reset)
    #expect(PhoneHomeUsageMeter(limit: limit, now: reset).reading == "Awaiting update")
    #expect(PhoneHomeUsageMeter(limit: try #require(two.windows.first), now: a3179Now).reading == "Not reported")
    let failed = PhoneUsageReport(limitsError: "Unavailable")
    let missing = PhoneHomeUsageAccount.claudeRows(failed, organizations: [a3179Org])
    #expect(missing.count == 2 && missing.flatMap(\.windows).allSatisfy { $0.percent == nil })
    #expect(PhoneHomeUsageAccount.claudeRows(failed, organizations: []).isEmpty)
    let ambiguous = PhoneHomeUsageAccount.claudeRows(report, organizations: [a3179Org, a3179Org])
    #expect(ambiguous.allSatisfy { $0.organization == nil })
}

@Test func a3179_activeRequiresAKnownClaudeChatAndItsOwnUniqueOrganization() {
    var work = WorkState()
    work.organizations = [a3179Org]
    work.projects = [.with { $0.projectID = "p"; $0.organizationID = "org" }]
    work.workspaces = [.with { $0.workspaceID = "w"; $0.projectID = "p" }]
    work.agents = [.with { $0.agentID = "studio"; $0.kind = .claude }]
    work.chats = [.with {
        $0.chatID = "chat"
        $0.workspaceID = "w"
        $0.account = "one"
        $0.agent = "studio"
    }]
    func active() -> String? { PhoneUsageSource.activeClaude(in: work, chatID: "chat") }
    #expect(active() == "one")
    #expect(PhoneUsageSource.activeClaude(in: work, chatID: "missing") == nil)
    work.agents[0].kind = .codex
    #expect(active() == nil)
    work.chats[0].agent = "claude"
    work.projects[0].organizationID = "other"
    #expect(active() == nil)
    work.projects[0].organizationID = "org"
    work.organizations.append(a3179Org)
    #expect(active() == nil)
}

@MainActor @Test func a3179_activeAccountDoesNotFollowTheSameChatIDOnAnotherMac() async throws {
    let folder = try PhoneTempFolder().make()
    defer { folder.remove() }
    let keys = MemoryDeviceKeys()
    let home = PhoneTestHost()
    let office = PhoneTestHost()
    var records: [HostRecord] = []
    for (name, host) in [("Home", home), ("Office", office)] {
        var snapshot = phoneSnapshot()
        snapshot.organizations = [a3179Org]
        snapshot.projects[0].organizationID = "org"
        snapshot.chats[0].agent = "claude"
        snapshot.chats[0].account = name == "Home" ? "one" : "two"
        await host.set(snapshot: snapshot)
        await host.set(session: phoneSession(), for: "chat-1")
        let url = try #require(URL(string: "ws://127.0.0.1:\(name == "Home" ? 7433 : 7434)/v1/socket"))
        records.append(try await pairedRecord(id: name, name: name, url: url, host: host, keys: keys))
    }
    try folder.records.save(records)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { PhoneTestDialer(host: $0.port == 7434 ? office : home, url: $0) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    func source(_ name: String) -> PhoneUsageSource? { .live(recordID: name, model: model, home: true) }
    await phoneEventually("paired hosts") { source("Home") != nil && source("Office") != nil }
    #expect(source("Home")?.activeClaude == nil && source("Office")?.activeClaude == nil)
    model.watchChat("chat-1", on: "Office")
    await phoneEventually("office session") { source("Office")?.activeClaude == "two" }
    #expect(source("Home")?.activeClaude == nil)
    let previous = try #require(source("Office"))
    model.watchChat("chat-1", on: "Home")
    await phoneEventually("home session") { source("Home")?.activeClaude == "one" }
    #expect(source("Office")?.activeClaude == nil)
    let loader = PhoneUsageLoader()
    await loader.load(.init(recordID: "Home", period: nil, connectionID: previous.connectionID), source: source("Home"))
    #expect(loader.report == nil)
    await model.stop()
}

#if os(macOS)
import AppKit

@MainActor @Observable private final class A3179Settings {
    var machine = PhoneMachineRow(recordID: "office", machine: .work, address: "work", link: .connected)
    var requests = 0

    func readings() -> BNLimitSamples {
        requests += 1
        return a3179History()
    }
}

private struct A3179SettingsView: View {
    let model: A3179Settings

    var body: some View {
        let home = PhoneMachineRow(recordID: "home", machine: .home, address: "home", link: .connected)
        var actions = WorkspacesActions.none
        var reading = TailnetSpeed()
        reading.tailnet = .with { $0.devices = [.with { $0.address = "work" }] }
        actions.network = .sample(["office": reading])
        return PhoneSettingsSheet(
            machines: [home, model.machine], actions: actions,
            usageSource: { _ in Issue.record("Usage is closed"); return nil },
            limitsSource: { id in
                #expect(id == "office" && model.machine.link == .connected)
                return PhoneUsageSource(
                    now: a3179Now, organizations: [a3179Org], activeClaude: "one",
                    limits: { _ in await model.readings() },
                    tokens: { _ in Issue.record("No token query in Settings"); return BNUsageReport() })
            }, selectedID: "office"
        ) { EmptyView() }
        .frame(width: PhoneTheme.Drawer.width)
    }
}

@MainActor @Test func a3179_settingsSwitchesAllCardsWithoutAnotherQueryAndKeepsRoutes() async throws {
    for size in [DynamicTypeSize.large, PhoneTheme.largestTextSize] {
        let model = A3179Settings()
        let (window, view) = PhoneSnapshot.laidOutView(of: A3179SettingsView(model: model), dynamicTypeSize: size)
        defer { withExtendedLifetime(window) {} }
        func nodes(_ id: String) -> [A3012Node] {
            view.layoutSubtreeIfNeeded()
            return a3012Nodes(view).filter { $0.id == "settings." + id }
        }
        await phoneEventually("two windows on both accounts") { nodes("accounts.window").count == 4 }
        #expect(model.requests == 1)
        for id in ["usage", "voice", "machines", "network", "appearance", "notifications", "accounts.machine"] {
            #expect(!nodes(id).isEmpty)
        }
        #expect(nodes("accounts.weekly_all").first?.press() == true)
        func weekFirst() -> Bool {
            let labels = nodes("accounts.window").compactMap { $0.object.accessibilityLabel?() ?? nil }
            return labels.count == 4 && labels[0].hasPrefix("This week") && labels[2].hasPrefix("This week")
        }
        await phoneEventually("the week is first on both accounts") { weekFirst() }
        #expect(model.requests == 1)
        #expect(nodes("accounts.refresh").first?.press() == true)
        await phoneEventually("refresh keeps the window choice") { model.requests == 2 && weekFirst() }
        model.machine.link = .connecting
        await phoneEventually("limits hidden on disconnect") { !nodes("accounts.note").isEmpty && nodes("accounts.window").isEmpty }
        #expect(model.requests == 2)
    }
}
#endif
