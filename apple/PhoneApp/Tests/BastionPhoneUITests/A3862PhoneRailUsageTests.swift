import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private func a3862Studio(_ id: String, _ alias: String) -> BNOrganization {
    .with {
        $0.organizationID = id
        $0.name = id
        $0.accounts = [.with { $0.accountID = id; $0.agent = "claude"; $0.name = alias }]
    }
}

private func a3862Report(_ scope: PhoneDrawerUsage) -> PhoneUsageReport {
    let now = scope.source.now
    let range = PhoneUsageRange(.today, now: now, timeZone: .current)
    var report = PhoneUsageReport(limitOwners: scope.source.organizations, limitSource: scope.source.homeLimits?.id)
    report.read(.with { history in
        history.samples = ["session", "weekly_all", "weekly_model"].map { name in
            .with {
                $0.agent = "claude"
                $0.account = scope.id.window.account
                $0.standardWindow = name
                $0.usedPercent = name == "session" ? 11 : name == "weekly_all" ? 29 : 93
                $0.tsMs = range.toMs - 1
                $0.resetsAtMs = range.toMs + (name == "session" ? 60_000 : 120_000)
            }
        }
    }, now: now, range: range)
    return report
}

@MainActor private func a3862Projects(_ model: PhoneModel, place: PhoneDrawerPlace) -> [PhoneRailProject] {
    let contents = PhoneDrawerValues(
        rows: PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date()),
        place: place, groupHosts: PhoneDrawerGroups.live(model))
    return PhoneRailProject.list(contents, hosts: model.hosts)
}

#if DEBUG || targetEnvironment(simulator)
@MainActor @Test func a3862_theProjectPanelAndHomeFollowTheOtherMacAndOrganizationUntilTheVisitEnds() async throws {
    let folder = try PhoneTempFolder().make()
    let keys = try FixtureHost.keys()
    let home = FixtureWorld()
    let office = PhoneTestHost()
    var snapshot = phoneSnapshot()
    snapshot.projects[0].kind = .git
    snapshot.projects[0].organizationID = "Second"
    snapshot.organizations = [a3862Studio("First", "Default"), a3862Studio("Second", "Design")]
    await office.set(snapshot: snapshot)
    let url = try #require(URL(string: "ws://127.0.0.1:7434/v1/socket"))
    let second = try await pairedRecord(id: "office", name: "Office", url: url, host: office, keys: keys)
    try folder.records.save([FixtureHost.record, second])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test",
        makeDialer: { endpoint in
            if endpoint == url { return PhoneTestDialer(host: office, url: endpoint) }
            return FixtureDialer(world: home)
        },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    let place = PhoneDrawerPlace.workspace(recordID: FixtureHost.recordID, workspaceID: "ws-tie", chatID: "tab-rule")
    func projects() -> [PhoneRailProject] { a3862Projects(model, place: place) }
    await phoneEventually("both Macs are current") { projects().contains { $0.id.record == "office" } }
    let local = try #require(projects().first { $0.selected })
    let remote = try #require(projects().first(where: { $0.id.record == "office" }))
    let visit = PhoneRailHome.Visit(local, place: place, model: model, selected: remote)
    #expect(visit.scope == remote.id && visit.current(local, place: place, model: model))
    let selected = try #require(PhoneDrawerUsage(project: remote, model: model))
    let current = try #require(PhoneDrawerUsage(project: local, model: model))
    #expect(selected.id.recordID == "office" && selected.organizationName == "Second")
    #expect(selected.id.window.account == "Design" && selected.id != current.id)
    let report = a3862Report(selected)
    let session = try #require(selected.reading(report, now: Date()))
    #expect(session.used == 0.11 && selected.reading(report, now: session.reset) == nil)
    #expect(selected.reading(report, now: session.reset, window: .week)?.used == 0.29)
    #expect(current.reading(report, now: Date()) == nil)
    let full = try #require(PhoneDrawerUsage(shown: true, hosts: model.hosts) { id in
        PhoneUsageSource.live(recordID: id, model: model, home: true)
    })
    #expect(full.id.recordID == local.id.record && full.id.window == current.id.window && full.id.project == nil)
    #expect(full.reading(report, now: Date()) == nil)

    await office.hold("host")
    await office.dropAll()
    await phoneEventually("new Office stream is held") { await office.subscribes.filter { $0 == "host" }.count > 1 }
    #expect(PhoneDrawerUsage(project: remote, model: model) == nil)
    #expect(selected.reading(report, now: Date()) == nil)
    #expect(!visit.current(local, place: place, model: model))
    try await office.release("host")
    await phoneEventually("Office project returns") { projects().contains { $0.id.record == "office" } }
    let next = try #require(projects().first(where: { $0.id.record == "office" }))
    let reconnected = try #require(PhoneDrawerUsage(project: next, model: model))
    #expect(reconnected.id != selected.id && reconnected.reading(report, now: Date()) == nil)
    var duplicate = snapshot.organizations[0]
    duplicate.accounts[0].name = "design"
    try await office.pushHostEvent(.with { $0.organizationUpserted = duplicate })
    await phoneEventually("ambiguous alias") { PhoneDrawerUsage(project: next, model: model) == nil }
    #expect(reconnected.reading(a3862Report(reconnected), now: Date()) == nil)
    try await office.pushHostEvent(.with { $0.organizationUpserted = snapshot.organizations[0] })
    await phoneEventually("alias unique again") { PhoneDrawerUsage(project: next, model: model) != nil }
    var changed = snapshot.projects[0]
    changed.organizationID = "First"
    try await office.pushHostEvent(.with { $0.projectUpserted = changed })
    await phoneEventually("project changes owner") { PhoneDrawerUsage(project: next, model: model) == nil }
    let moved = try #require(projects().first(where: { $0.id.record == "office" }))
    #expect(PhoneDrawerUsage(project: moved, model: model)?.id.window.account == "Default")
    #expect(reconnected.reading(a3862Report(reconnected), now: Date()) == nil)
    #expect(model.chat == nil)
}
#endif

@MainActor @Test func a3862_severalAccountsNeedTheSelectedChatAndCannotKeepItsOldAlias() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    var snapshot = phoneSnapshot()
    snapshot.projects[0].kind = .git
    snapshot.projects[0].organizationID = "Team"
    var owner = a3862Studio("Team", "Main")
    owner.accounts.append(.with { $0.accountID = "backup"; $0.agent = "claude"; $0.name = "Backup" })
    snapshot.organizations = [owner]
    snapshot.chats[0].account = "Backup"
    snapshot.chats[0].agent = "claude"
    await setup.host.set(snapshot: snapshot)
    let model = setup.model
    let record = setup.record.id
    let place = PhoneDrawerPlace.workspace(recordID: record, workspaceID: "ws-1", chatID: "chat-1")
    model.start()
    model.setActive(true, chatID: nil)
    setup.notifier.sceneChanged(active: true)
    await phoneEventually("selected project") { !a3862Projects(model, place: place).isEmpty }
    let project = try #require(a3862Projects(model, place: place).first)
    func meter() -> PhoneDrawerUsage? { PhoneDrawerUsage(project: project, model: model) }
    #expect(meter() == nil)
    model.watchChat("chat-1", on: record)
    await phoneEventually("the selected chat confirms the non-default account") { meter()?.id.window.account == "Backup" }
    let original = try #require(meter())
    let report = a3862Report(original)
    #expect(original.reading(report, now: Date()) != nil)
    var moved = snapshot.chats[0]
    moved.account = "Main"
    try await setup.host.pushHostEvent(.with { $0.chatUpserted = moved })
    await phoneEventually("new account") { meter()?.id.window.account == "Main" }
    #expect(original.reading(report, now: Date()) == nil)
    #expect(meter()?.reading(report, now: Date()) == nil)
}
