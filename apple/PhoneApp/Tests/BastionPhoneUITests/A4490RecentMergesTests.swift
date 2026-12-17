import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

private struct MergeDialer4490: TransportDialer {
    let host: PhoneTestHost
    let endpoint: URL?

    func dial() async -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        return Link(inner: PhoneTestTransport(host: host, dial: dial, wire: wire))
    }

    private struct Link: Transport {
        let inner: PhoneTestTransport

        func send(_ frame: Data) async throws {
            guard case .message(let message) = try FrameCodec.decodeFromClient(frame),
                  case .command(let command)? = message.body, case .readProjectMerges(let target)? = command.body
            else { return try await inner.send(frame) }
            var reply = BNHostMessage()
            reply.commandResult.commandID = command.commandID
            reply.commandResult.projectMerges.target = target
            reply.commandResult.projectMerges.cut = true
            let start = Date(timeIntervalSince1970: Double(target.fromMs) / 1000)
            reply.commandResult.projectMerges.merges = [.with { $0.number = 7; $0.mergedAt = start.ISO8601Format() }]
            await inner.wire.push(try FrameCodec.encode(reply))
        }

        func receive() async throws -> Data? { try await inner.receive() }
        func close() async { await inner.close() }
    }
}

@MainActor @Test func a4490_recentRowsBelongToOneActiveDayAndOneCheck() async throws {
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let folder = try PhoneTempFolder().make()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    let login = BastionID.make(), owner = BastionID.make()
    var snapshot = BNHostSnapshot()
    snapshot.gitLogins = [.with { $0.gitLoginID = login; $0.state = .loggedIn }]
    snapshot.organizations = [.with {
        $0.organizationID = owner; $0.name = "Studio"; $0.createdMs = 1; $0.gitLoginID = login
    }]
    snapshot.projects = [.with {
        $0.projectID = BastionID.make(); $0.name = "Alpine"; $0.organizationID = owner; $0.createdMs = 2
        $0.kind = .git; $0.originURL = "https://github.com/studio/alpine.git"
    }]
    await host.set(snapshot: snapshot)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(), colorFor: { _ in "#4ade80" },
        build: "test", makeDialer: { MergeDialer4490(host: host, endpoint: $0) }, hasTailnet: { true }, timing: phoneTestTiming)
    defer { Task { await model.stop(); folder.remove() } }
    model.start()
    model.setActive(true, chatID: nil)
    await phoneEventually("current project") { model.hosts.first?.work.projects.count == 1 && model.hosts.first?.catchingUp == false }
    let hosts = model.hosts
    let now = Date()
    let machines = PhoneRoot.workspacesValues(hosts: hosts, facts: [:], notificationsOff: false, now: now).machines
    let home = PhoneHomeValues.of(rows: [], needsYou: NeedsYouValues(host: .home), machines: machines,
                                  projects: PhoneRoot.dashboardProjects(hosts), hosts: hosts)
    let checks = PhoneProjectMerges()
    let day = PhoneProjectMerges.Day(now, zone: .gmt)
    func choices() -> [PhoneProjectMerges.Choice] { checks.choices(home, model: model) }
    let picked = try #require(choices().first)
    checks.check(picked, day: day, home: home, model: model)
    await phoneEventually("first checked report") { checks.reading?.status == .checked(count: 1, cut: true) }
    let first = try #require(checks.current(in: choices(), day: day))
    #expect(first.merges.map(\.number) == [7])
    #expect(first.merges.first?.mergedAt == day.start)
    #expect(first.detail.hasPrefix("At least 1 pull request"))
    let otherZone = try #require(TimeZone(identifier: "Africa/Abidjan"))
    #expect(checks.current(in: choices(), day: .init(now, zone: otherZone)) == nil)
    #expect(checks.current(in: choices(), day: .init(day.start.addingTimeInterval(-1), zone: .gmt)) == nil)
    checks.check(picked, day: day, home: home, model: model)
    #expect(checks.reading?.merges.isEmpty == true)
    await phoneEventually("a new disclosure for the same rows") { checks.reading?.merges.count == 1 }
    #expect(checks.reading?.id != first.id)
    model.setActive(false, chatID: nil)
    #expect(checks.current(in: choices(), day: day) == nil)
    checks.leave()
    #expect(checks.reading == nil)
}
