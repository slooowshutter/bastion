import Foundation
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

#if DEBUG || targetEnvironment(simulator)
/// Both Macs have a Codex chat. Only the second Mac reports the program missing.
private struct A4541Dialer: TransportDialer {
    let fixture: FixtureDialer
    var endpoint: URL? { fixture.endpoint }

    func dial() async throws -> any Transport {
        Link(inner: try await fixture.dial(), studio: fixture.comparison == .work)
    }

    struct Link: Transport {
        let inner: any Transport
        let studio: Bool

        func send(_ frame: Data) async throws { try await inner.send(frame) }
        func close() async { await inner.close() }

        func receive() async throws -> Data? {
            guard let frame = try await inner.receive() else { return nil }
            guard case .message(var message) = try FrameCodec.decodeFromHost(frame) else { return frame }
            if case .host = message.resumeReset.state {
                let project = BastionID.make(), space = BastionID.make()
                message.resumeReset.host.snapshot.projects.append(.with {
                    $0.projectID = project
                    $0.kind = .git
                    $0.name = "Atlas"
                    $0.createdMs = 1
                })
                message.resumeReset.host.snapshot.workspaces.append(.with {
                    $0.workspaceID = space
                    $0.projectID = project
                    $0.name = studio ? "Reports" : "Search"
                    $0.createdMs = 2
                    $0.state = .ready
                })
                message.resumeReset.host.snapshot.chats.append(.with {
                    $0.chatID = BastionID.make()
                    $0.workspaceID = space
                    $0.agent = "codex"
                    $0.state = .idle
                    $0.createdMs = 3
                })
            } else if studio, message.commandResult.agentStatus.agentID == "codex" {
                message.commandResult.agentStatus = .with { $0.agentID = "codex"; $0.account = "a"; $0.found = false }
            } else {
                return frame
            }
            return try FrameCodec.encode(message)
        }
    }
}

@MainActor @Test func a4541_onlyTheCurrentCheckedPairCanShowWorkspaceReferences() async throws {
    let folder = try PhoneTempFolder().make()
    let home = FixtureWorld(), work = FixtureWorld()
    try folder.records.save([FixtureHost.record, FixtureToolComparison.record])
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: try FixtureHost.keys(), life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { url in
            A4541Dialer(fixture: url == FixtureHost.awayEndpoint ? FixtureDialer(world: work, comparison: .work) :
                FixtureDialer(world: home, comparison: .home))
        }, hasTailnet: { true }, timing: phoneTestTiming)
    defer { Task { await model.stop(); folder.remove() } }
    model.start()
    let checks = PhoneToolsComparisonChecks()
    @MainActor func rows() -> [PhoneMachineRow] {
        PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    }
    @MainActor func options() -> [PhoneToolsComparisonChecks.Target] {
        PhoneToolsComparisonChecks.options(rows(), model: model)
    }
    await phoneEventually("Both Macs reported their agent registry") {
        let list = options()
        return list.count == 2 && list.allSatisfy { $0.mac.checks["codex"] == .unchecked }
    }
    let pair = checks.selection(options())
    try #require(pair.count == 2)
    #expect(checks.currentResults(for: pair, machines: rows(), model: model).isEmpty)
    #expect(await work.agentChecks.isEmpty)
    checks.check(pair, machines: rows(), model: model)
    await phoneEventually("Explicit check completed") { !checks.busy }
    let result = checks.currentResults(for: pair, machines: rows(), model: model)
    let checked = try #require(result[FixtureToolComparison.record.id])
    #expect(checked.workspaceWarnings["codex"] == "\(checked.name) · Atlas › Reports has a chat assigned to Codex.")
    #expect(result[FixtureHost.record.id]?.workspaceWarnings.isEmpty == true)
    #expect(checks.currentResults(for: pair, machines: rows() + rows(), model: model).isEmpty)
    model.modelListsConnection[checked.id, default: 0] += 1
    #expect(checks.currentResults(for: pair, machines: rows(), model: model).isEmpty)
    #expect(await home.agentChecks.count == 2)
    #expect(await work.agentChecks.count == 2)
}
#endif
