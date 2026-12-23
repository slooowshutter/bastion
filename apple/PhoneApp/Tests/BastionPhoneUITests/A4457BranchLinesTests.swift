import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

private func a4457Snapshot() -> BNHostSnapshot {
    var snapshot = BNHostSnapshot()
    let owner = BNOrganization.with {
        $0.organizationID = BastionID.make()
        $0.name = "Studio"
        $0.createdMs = 1
    }
    snapshot.organizations = [owner]
    for name in ["Atlas", "Notes"] {
        let project = BNProject.with {
            $0.projectID = BastionID.make()
            $0.name = name
            $0.kind = .git
            $0.organizationID = owner.organizationID
            $0.createdMs = 2
            $0.settings.baseBranch = "main"
        }
        snapshot.projects.append(project)
        snapshot.workspaces.append(.with {
            $0.workspaceID = BastionID.make()
            $0.projectID = project.projectID
            $0.name = "New layout"
            $0.state = .ready
            $0.branch = "work/café"
            $0.createdMs = 3
        })
    }
    return snapshot
}

@MainActor @Test func a4457_completeHistoryUsesEveryCommitBetweenMidnightAndTap() throws {
    typealias Status = PhoneBranchLines.Status
    let snapshot = a4457Snapshot()
    let request = try #require(BranchHistory.Request(workspace: snapshot.workspaces[0], project: snapshot.projects[0]))
    let zone = try #require(TimeZone(identifier: "Europe/Paris"))
    let tap = try Date("2026-10-25T22:59:59Z", strategy: .iso8601)
    let day = PhoneBranchLines.Day(tap, zone: zone)
    let bounds = try #require(day.bounds(at: tap))
    let midnight = try Date("2026-10-24T22:00:00Z", strategy: .iso8601)
    #expect(bounds.from == UInt64(midnight.timeIntervalSince1970 * 1000))
    var reply = BNBranchCommits()
    reply.target = request.target
    reply.head = String(repeating: "a", count: 40)
    reply.base = String(repeating: "f", count: 40)
    func status() throws -> Status {
        guard let history = try BranchHistory(reply, request: request, hostID: BastionID.make()) else {
            Issue.record("The branch history fixture must match the selected request")
            return .unavailable("Missing history")
        }
        return Status(history, bounds: bounds)
    }
    #expect(try status() == .checked(added: 0, removed: 0))
    func commit(_ digit: String, _ when: UInt64, _ added: UInt64, _ removed: UInt64) -> BNBranchCommit {
        .with {
            $0.sha = String(repeating: digit, count: 40)
            $0.committedMs = when
            $0.files = 1
            $0.linesAdded = added
            $0.linesRemoved = removed
        }
    }
    reply.commits = [
        commit("a", bounds.from - 1000, .max, .max), commit("b", bounds.through, .max, .max),
        commit("c", bounds.from, 6, 3), commit("d", bounds.through - 1000, 2, 7)
    ]
    #expect(try status() == .checked(added: 8, removed: 10))
    reply.cut = true
    #expect(try status() == .incomplete)
    reply.cut = false
    reply.commits[2].linesAdded = .max
    #expect(try status() == .overflow)
    reply.commits[2].linesAdded = 0
    reply.commits[3].linesRemoved = .max
    #expect(try status() == .overflow)
}

@MainActor @Test func a4457_selectionAndRecheckStayOnOneVisibleBranch() async throws {
    let setup = try await A710Setup.make(bundle: nil, inFront: true, start: false)
    defer { Task { await setup.end() } }
    let snapshot = a4457Snapshot()
    let model = setup.model
    await setup.host.set(snapshot: snapshot)
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("two projects on one Mac") {
        model.hosts.first?.work.workspaces.count == 2 && model.hosts.first?.catchingUp == false
    }
    let hosts = model.hosts
    let machines = PhoneRoot.workspacesValues(hosts: hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let home = PhoneHomeValues.of(rows: [], needsYou: NeedsYouValues(host: .home), machines: machines,
                                  projects: PhoneRoot.dashboardProjects(hosts), hosts: hosts)
    let checks = PhoneBranchLines()
    let now = Date()
    let day = PhoneBranchLines.Day(now, zone: .gmt)
    func choices() -> [PhoneBranchLines.Choice] { checks.choices(home, model: model) }
    func requests() async -> [BNReadBranchCommits] {
        await setup.host.commands.compactMap { if case .readBranchCommits(let request) = $0 { request } else { nil } }
    }
    let options = choices()
    #expect(options.count == 2 && Set(options.map(\.label)).count == 2)
    let picked = try #require(options.first { $0.tools.project.name == "Notes" })
    #expect(picked.label == "work/café · New layout · Notes on Home Mac")
    var offline = home
    offline.syncedRecordIDs = []
    #expect(checks.choices(offline, model: model).isEmpty)
    #expect(await requests().isEmpty)
    func check() { checks.check(picked, day: day, home: home, model: model) }
    check()
    check()
    #expect(checks.current(in: choices(), day: day)?.status == .checking)
    await phoneEventually("unsupported history on an older host") {
        if case .unavailable = checks.reading?.status { return true }
        return false
    }
    #expect(await requests() == [picked.request.target])
    let otherZone = try #require(TimeZone(identifier: "Africa/Abidjan"))
    #expect(checks.current(in: choices(), day: .init(now, zone: otherZone)) == nil)
    #expect(checks.current(in: choices(), day: .init(day.start.addingTimeInterval(-1), zone: .gmt)) == nil)
    check()
    await phoneEventually("recheck completes") { checks.reading?.status != .checking }
    #expect(await requests() == [picked.request.target, picked.request.target])

    var space = snapshot.workspaces[1]
    space.branch = "work/cafe\u{301}"
    try await setup.host.pushHostEvent(.with { $0.workspaceUpserted = space })
    await phoneEventually("a different Git ref with the same spelling") { !choices().contains(picked) }
    #expect(checks.current(in: choices(), day: day) == nil)
    check()
    await phoneEventually("stale menu discarded") { checks.reading == nil }
    let fresh = try #require(choices().first { $0.id == picked.id })
    model.modelListsConnection[picked.id.recordID, default: 0] += 1
    #expect(!choices().contains(fresh))
    let replacement = try #require(choices().first { $0.id == picked.id })
    checks.check(replacement, day: day, home: home, model: model)
    checks.leave()
    checks.check(replacement, day: day, home: home, model: model)
    #expect(checks.reading == nil)
    space.archivedMs = 100
    try await setup.host.pushHostEvent(.with { $0.workspaceUpserted = space })
    await phoneEventually("archived workspace removed") { choices().count == 1 }
    #expect(choices().first?.tools.project.name == "Atlas")
    model.setActive(false, chatID: nil)
    #expect(choices().isEmpty)
    #expect(await requests().count == 2)
}
