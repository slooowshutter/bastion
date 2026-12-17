import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4477_railChecksOnlyItsVisibleProjectAndExpiresTheMenuOnReturn() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let login = BNGitLogin.with {
        $0.gitLoginID = BastionID.make()
        $0.state = .loggedIn
    }
    let owner = BNOrganization.with {
        $0.organizationID = BastionID.make()
        $0.createdMs = 1
        $0.name = "Studio"
        $0.gitLoginID = login.gitLoginID
    }
    var snapshot = phoneSnapshot()
    snapshot.gitLogins = [login]
    snapshot.organizations = [owner]
    snapshot.projects = ["one", "two"].map { account in
        BNProject.with {
            $0.projectID = BastionID.make()
            $0.organizationID = owner.organizationID
            $0.createdMs = 2
            $0.kind = .git
            $0.name = "Sample"
            $0.originURL = "https://github.com/\(account)/sample.git"
        }
    }
    snapshot.workspaces[0].projectID = snapshot.projects[0].projectID
    snapshot.workspaces[0].createdMs = 3
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    let place = PhoneDrawerPlace.workspace(recordID: setup.record.id, workspaceID: "ws-1", chatID: "chat-1")
    @MainActor func projects() -> [PhoneRailProject] {
        let contents = PhoneDrawerValues(rows: PhoneRoot.drawerRows(hosts: model.hosts, facts: [:], now: Date()),
                                         place: place, groupHosts: PhoneDrawerGroups.live(model))
        return PhoneRailProject.list(contents, hosts: model.hosts)
    }
    await phoneEventually("the current workspace and second same-name project are available") { projects().count == 2 }
    let origin = try #require(projects().first { $0.selected })
    let selected = try #require(projects().first { !$0.selected })
    let hosts = model.hosts
    let machines = PhoneRoot.workspacesValues(hosts: hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let home = PhoneHomeValues.of(rows: [], needsYou: NeedsYouValues(host: .home), machines: machines,
                                  projects: PhoneRoot.dashboardProjects(hosts), hosts: hosts)
    let checks = PhoneProjectMerges()
    let day = PhoneProjectMerges.Day(Date(), zone: .gmt)
    let visit = PhoneRailHome.Visit(origin, place: place, model: model, selected: selected)
    var shown: PhoneRailHome.Visit? = visit
    let rail = PhoneRailHome.MergeCheck(model: model, visit: visit) {
        shown == visit && visit.current(origin, place: place, model: model) && selected.current(model)
    }
    func requests() async -> [BNReadProjectMerges] {
        await setup.host.commands.compactMap { if case .readProjectMerges(let request) = $0 { request } else { nil } }
    }
    let choices = checks.choices(home, model: model, rail: rail)
    #expect(choices.map(\.repo) == ["two/sample"])
    let pick = try #require(choices.first)
    let other = try #require(checks.choices(home, model: model).first { $0.repo == "one/sample" })
    checks.check(other, day: day, home: home, model: model, rail: rail)
    #expect(checks.reading == nil)
    #expect(await requests().isEmpty)

    checks.check(pick, day: day, home: home, model: model, rail: rail)
    shown = nil
    await phoneEventually("a hidden panel retires the pending request before submission") { checks.reading == nil }
    #expect(checks.choices(home, model: model, rail: rail).isEmpty)
    #expect(await requests().isEmpty)

    let next = PhoneRailHome.Visit(origin, place: place, model: model, selected: selected)
    shown = next
    checks.check(pick, day: day, home: home, model: model, rail: rail)
    #expect(checks.reading == nil)
    let reopened = PhoneRailHome.MergeCheck(model: model, visit: next) { shown == next }
    let fresh = try #require(checks.choices(home, model: model, rail: reopened).first)
    #expect(await requests().isEmpty)
    checks.check(fresh, day: day, home: home, model: model, rail: reopened)
    await phoneEventually("an unsupported reply cannot establish a merge count") { checks.reading?.status == .unavailable }
    let sent = await requests()
    #expect(sent.map(\.projectID) == [selected.id.project])
    #expect(sent.map(\.repo) == ["two/sample"])
    shown = nil
    #expect(checks.current(in: checks.choices(home, model: model, rail: reopened), day: day) == nil)
}
