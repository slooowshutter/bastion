import SwiftUI
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a3859_liveAgentCountsAndOriginExpireOnReconnectionWithoutAnyChatWatch() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    var snapshot = phoneSnapshot(chatState: .running)
    snapshot.projects[0].kind = .git
    snapshot.projects[0].createdMs = 1
    snapshot.workspaces[0].createdMs = 2
    snapshot.agents = AgentSamples.agents.filter { $0.agentID == "claude" }
    snapshot.chats[0].agent = "claude"
    snapshot.chats[0].createdMs = 3
    var idle = snapshot.chats[0]
    idle.chatID = "idle"
    idle.title = "Idle"
    idle.state = .idle
    snapshot.chats.append(idle)
    await setup.host.set(snapshot: snapshot)
    let model = setup.model
    model.start()
    model.setActive(true, chatID: nil)
    setup.notifier.sceneChanged(active: true)
    let place = PhoneDrawerPlace.workspace(recordID: setup.record.id, workspaceID: "ws-1", chatID: "chat-1")
    func origin() -> PhoneRailProject? {
        let contents = PhoneDrawerValues(rows: PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date()),
                                         place: place, groupHosts: PhoneDrawerGroups.live(model))
        return PhoneRailProject.list(contents, hosts: model.hosts).first(where: \.selected)
    }
    await phoneEventually("selected chat is current") { origin() != nil }
    let project = try #require(origin())
    let visit = PhoneRailHome.Visit(project, place: place, model: model)
    #expect(visit.current(project, place: place, model: model))
    #expect(!visit.current(project, place: .dashboard, model: model))
    #expect(visit != PhoneRailHome.Visit(project, place: place, model: model))

    let subscriptions = await setup.host.subscribes
    var mac = PhoneMachineRow(recordID: setup.record.id, machine: .home, address: "", link: .connected)
    let rows = PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date())
    var home = PhoneHomeValues.of(rows: rows, needsYou: 0, machines: [mac])
    home.syncedRecordIDs = [mac.id]
    let panel = PhoneRailHome(values: home, details: PhoneAgentControls(model).details(in: home), pick: { _ in })
    #expect(panel.details.working[mac.id]?.map(\.chat.id) == ["chat-1"])
    #expect(panel.status(mac) == "2 agents")
    mac.link = .problem(.updateHost)
    #expect(panel.status(mac) == "Needs an update")
    #expect(await setup.host.subscribes == subscriptions)
    #expect(model.chat == nil)

    await setup.host.hold("host")
    await setup.host.dropAll()
    await phoneEventually("new host stream") { await setup.host.subscribes.filter { $0 == "host" }.count > 1 }
    #expect(!visit.current(project, place: place, model: model))
    try await setup.host.release("host")
    await phoneEventually("project available again") { origin() != nil }
    let reconnected = try #require(origin())
    #expect(!visit.current(reconnected, place: place, model: model))
    #expect(await setup.answers().isEmpty)
}

#if os(macOS)
import AppKit

@MainActor @Observable private final class A3859Account {
    let now = Date()
    var reads = 0
    var current = true
    var routes: [String] = []

    func limits() -> BNLimitSamples {
        reads += 1
        return .with { history in
            history.samples = ["session", "weekly_all", "weekly_model"].map { name in
                .with {
                    $0.account = "Studio"
                    $0.agent = "claude"
                    $0.standardWindow = name
                    $0.usedPercent = name == "session" ? 21 : name == "weekly_all" ? 38 : 92
                    $0.tsMs = UInt64(now.timeIntervalSince1970 * 1000) - 1
                    $0.resetsAtMs = UInt64(now.addingTimeInterval(3600).timeIntervalSince1970 * 1000)
                }
            }
        }
    }

    func pick(_ choice: PhoneRail.Pick) {
        switch choice {
        case .reveal: routes.append("back")
        case .dashboard: routes.append("dashboard")
        case .machines: routes.append("machines")
        default: Issue.record("Unexpected direct action")
        }
    }
}

private struct A3859Mounted: View {
    let owner: A3859Account
    let usage: PhoneDrawerUsage
    let spend: PhoneToday.Spend
    let home: PhoneHomeValues
    @State private var meter: PhoneUsageLoader?
    var body: some View {
        HStack(spacing: 0) {
            PhoneDrawerAccount(values: .init(), usage: usage, open: {}, rail: true, meter: $meter)
                .frame(width: PhoneTheme.Rail.width)
            PhoneRailHome(values: home, details: .init(), usage: usage, meter: meter,
                          spending: [usage.id.recordID: spend], pick: owner.pick)
        }
        .frame(width: PhoneTheme.Drawer.width - PhoneTheme.Metric.tap, height: 900)
        .environment(\.timeZone, spend.zone)
    }
}

@MainActor @Test func a3859_narrowHomeSharesOnlyItsVerifiedAccountAndExposesSafeActions() async throws {
    let owner = A3859Account()
    var host = NeedsYouChiefSample.host
    host.record.firstHostID = "paired"
    host.host.epoch = 1
    host.work.organizations = [.with {
        $0.organizationID = "team"
        $0.name = "Team"
        $0.accounts = [.with { $0.accountID = "acct"; $0.agent = "claude"; $0.name = "Studio" }]
    }]
    let machine = PhoneToolActivity.Identity(recordID: host.id, hostID: "paired", connection: ObjectIdentifier(owner),
                                             generation: 1, epoch: 1)
    var source = PhoneUsageSource(
        connectionID: machine.connection, now: owner.now, organizations: host.work.organizations,
        limits: { _ in await owner.limits() },
        tokens: { _ in Issue.record("Unexpected usage request"); return .init() })
    source.homeLimits = (.init(machine: machine, epoch: 1), { owner.current })
    source.tools = .init(identity: machine, query: { _ in Issue.record("Unexpected tool read"); return .init() })
    let usage = try #require(PhoneDrawerUsage(shown: true, hosts: [host]) { _ in source })
    let day = try #require(PhoneToday.Window(now: owner.now, zone: .current))
    let totals = try #require(PhoneToday.Totals(.with { report in
        report.rows = [.with { $0.keys = [day.today.first ?? ""]; $0.turns = 1; $0.costReportedUsd = 4 }]
    }, window: day))
    let spend = PhoneToday.Spend(id: machine, window: day, totals: totals)
    #expect(spend.line(on: source, now: Date(), zone: day.zone)?.contains("$4.00 reported") == true)
    var row = try #require(PhoneDrawerSample.home.rows.first)
    row.stage = .readyToMerge
    row.recordID = host.id
    row.fromSyncedHost = true
    let mac = PhoneMachineRow(recordID: host.id, machine: .home, address: "", link: .connected)
    var home = PhoneHomeValues.of(rows: [row], needsYou: 0, machines: [mac])
    home.syncedRecordIDs = [host.id]
    let (window, view) = PhoneSnapshot.laidOutView(
        of: A3859Mounted(owner: owner, usage: usage, spend: spend, home: home), dynamicTypeSize: PhoneTheme.largestTextSize)
    defer { window.orderOut(nil) }
    func item(_ id: String) -> A3012Node? {
        view.layoutSubtreeIfNeeded()
        return a3012Nodes(view).first { $0.id == "rail.home." + id }
    }
    await phoneEventually("the rail's single reading supplies both windows and existing daily spending") {
        item("session.window") != nil && item("weekly_all.window") != nil && item("spend") != nil
    }
    #expect(item("session.window") != nil)
    #expect(item("weekly_all.window") != nil)
    #expect(item("spend") != nil)
    #expect(owner.reads == 1)
    #expect(item("weekly_model.window") == nil)
    #expect(item("ready." + row.id) != nil)
    #expect(!a3012Nodes(view).contains { $0.id?.hasPrefix("home.ship.") == true })
    #expect(item("dashboard")?.press() == true)
    #expect(item("machine." + host.id)?.press() == true)
    #expect(a3012Nodes(view).first { $0.id == "rail.back" }?.press() == true)
    #expect(owner.routes == ["dashboard", "machines", "back"])
    owner.current = false
    await phoneEventually("no old limits or spending after the session changes") {
        item("session.window") == nil && item("weekly_all.window") == nil && item("spend") == nil
    }
    #expect(owner.reads == 1)
}
#endif
