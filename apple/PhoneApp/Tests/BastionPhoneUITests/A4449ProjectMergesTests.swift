import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

@MainActor @Test func a4449_localMidnightToTapIncludesShortAndLongDays() throws {
    let zone = try #require(TimeZone(identifier: "Europe/Paris"))
    for (midnight, beforeNext) in [("2026-03-28T23:00:00Z", "2026-03-29T21:59:59Z"),
                                   ("2026-10-24T22:00:00Z", "2026-10-25T22:59:59Z")] {
        let start = try Date(midnight, strategy: .iso8601)
        let tap = try Date(beforeNext, strategy: .iso8601)
        let day = PhoneProjectMerges.Day(tap, zone: zone)
        let bounds = try #require(day.bounds(at: tap))
        #expect(bounds.from == UInt64(start.timeIntervalSince1970 * 1000))
        #expect(bounds.through == UInt64(tap.timeIntervalSince1970 * 1000))
        #expect(day.bounds(at: tap.addingTimeInterval(1)) == nil)
        #expect(day.bounds(at: start) == nil)
    }
}

@MainActor @Test func a4449_incompleteNeverShowsZero() {
    typealias Status = PhoneProjectMerges.Status
    #expect(Status.checked(count: 0, cut: true).text == "Incomplete results")
    #expect(Status.checked(count: 0, cut: false).text == "0 pull requests")
    #expect(Status.checked(count: 1, cut: true).text == "At least 1 pull request")
    #expect(Status.checked(count: 2, cut: false).text == "2 pull requests")
    #expect(Status.checking.text != Status.unavailable.text)
}

@MainActor @Test func a4449_oneExplicitReadIsBoundToThisVisitAndRepository() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let model = setup.model
    let login = BNGitLogin.with {
        $0.gitLoginID = BastionID.make()
        $0.state = .loggedIn
    }
    let owner = BNOrganization.with {
        $0.organizationID = BastionID.make()
        $0.name = "Studio"
        $0.gitLoginID = login.gitLoginID
        $0.createdMs = 1
    }
    var snapshot = BNHostSnapshot()
    snapshot.organizations = [owner]
    snapshot.gitLogins = [login]
    snapshot.projects = ["one", "two"].map { account in
        BNProject.with {
            $0.name = "sample"
            $0.projectID = BastionID.make()
            $0.organizationID = owner.organizationID
            $0.kind = .git
            $0.createdMs = 2
            $0.originURL = "https://github.com/\(account)/sample.git/"
        }
    }
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("two projects with no open workspaces") {
        model.hosts.first?.work.projects.count == 2 && model.hosts.first?.catchingUp == false
    }
    let hosts = model.hosts
    let machines = PhoneRoot.workspacesValues(hosts: hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let home = PhoneHomeValues.of(rows: [], needsYou: NeedsYouValues(host: .home), machines: machines,
                                  projects: PhoneRoot.dashboardProjects(hosts), hosts: hosts)
    let checks = PhoneProjectMerges()
    let now = Date()
    let day = PhoneProjectMerges.Day(now, zone: .gmt)
    func choices() -> [PhoneProjectMerges.Choice] { checks.choices(home, model: model) }
    func requests() async -> [BNReadProjectMerges] {
        await setup.host.commands.compactMap { if case .readProjectMerges(let request) = $0 { request } else { nil } }
    }
    let options = choices()
    #expect(options.count == 2)
    let picked = try #require(options.first { $0.repo == "two/sample" })
    #expect(picked.label == "two/sample on Home Mac")
    var offline = home
    offline.syncedRecordIDs = []
    #expect(checks.choices(offline, model: model).isEmpty)
    var duplicate = home
    duplicate.projects.append(picked.tools.project)
    #expect(checks.choices(duplicate, model: model).map(\.repo) == ["one/sample"])
    var ambiguous = home
    var secondMac = try #require(machines.first)
    secondMac.recordID = BastionID.make()
    ambiguous.machines.append(secondMac)
    var secondProject = picked.tools.project
    secondProject.recordID = secondMac.recordID
    ambiguous.projects.append(secondProject)
    #expect(checks.choices(ambiguous, model: model).isEmpty)
    checks.check(picked, day: day, home: ambiguous, model: model)
    #expect(checks.reading == nil)
    #expect(await requests().isEmpty)

    checks.check(picked, day: day, home: home, model: model)
    checks.check(picked, day: day, home: home, model: model)
    #expect(checks.current(in: choices(), day: day)?.status == .checking)
    #expect(checks.current(in: checks.choices(ambiguous, model: model), day: day) == nil)
    // This host answers an unsupported command with Done, which cannot establish a count.
    await phoneEventually("an older host returns no merge report") { checks.reading?.status == .unavailable }
    let sent = await requests()
    #expect(sent.count == 1)
    let request = try #require(sent.first)
    #expect(request.projectID == snapshot.projects[1].projectID)
    #expect(request.repo == "two/sample")
    #expect(request.organizationID == owner.organizationID && request.gitLoginID == login.gitLoginID)
    #expect(request.fromMs == UInt64(day.start.timeIntervalSince1970 * 1000))
    let sameOffset = try #require(TimeZone(identifier: "Africa/Abidjan"))
    #expect(checks.current(in: choices(), day: .init(now, zone: sameOffset)) == nil)
    #expect(checks.current(in: choices(), day: .init(day.start.addingTimeInterval(-1), zone: .gmt)) == nil)

    let record = picked.tools.project.recordID
    let generation = model.modelListsConnection[record]
    model.modelListsConnection[record, default: 0] += 1
    #expect(checks.current(in: choices(), day: day) == nil)
    checks.check(picked, day: day, home: home, model: model)
    checks.leave()
    model.modelListsConnection[record] = generation
    checks.check(picked, day: day, home: home, model: model)
    #expect(checks.reading == nil)
    let fresh = try #require(choices().first { $0.repo == picked.repo })
    checks.check(fresh, day: day, home: home, model: model)
    checks.leave()
    await Task.yield()
    #expect(checks.reading == nil)
    #expect(await requests().count == 1)

    let beforeChange = try #require(choices().first)
    var copy = snapshot.projects[1]
    copy.projectID = BastionID.make()
    copy.originURL = "git@github.com:TWO/Sample.git"
    try await setup.host.pushHostEvent(.with { $0.projectUpserted = copy })
    await phoneEventually("the other repository now has two projects") { model.hosts.first?.work.projects.contains(copy) == true }
    #expect(choices().map(\.repo) == ["one/sample"])
    var changed = owner
    changed.gitLoginID = BastionID.make()
    try await setup.host.pushHostEvent(.with { $0.organizationUpserted = changed })
    await phoneEventually("the login is no longer assigned") { model.hosts.first?.work.organizations.first == changed }
    #expect(choices().isEmpty)
    checks.check(beforeChange, day: day, home: home, model: model)
    #expect(checks.reading == nil)
    try await setup.host.pushHostEvent(.with { $0.organizationUpserted = owner })
    await phoneEventually("the login is assigned again") { choices().count == 1 }
    model.setActive(false, chatID: nil)
    #expect(choices().isEmpty)
    #expect(await requests().count == 1)
}
