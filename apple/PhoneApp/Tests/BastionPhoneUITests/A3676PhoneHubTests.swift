import SwiftUI
import Testing
@testable import BastionKit
@testable import BastionPhoneUI

private func server76() -> BNMcpServer {
    .with {
        $0.serverID = BastionID.make()
        $0.name = "docs"
        $0.enabled = true
        $0.transport = .http
        $0.state = .failed
    }
}

@MainActor @Test func a3676_onlyAnUnambiguousEnabledFailureCanRetry() {
    var server = server76()
    #expect(PhoneToolServer(server).retryID != nil)
    var host = NeedsYouChiefSample.host
    var reset = BNHostMessage()
    reset.resumeReset.host.snapshot.mcpServers = [server, server]
    host.receiveTools(reset, previousSequence: 0, effect: .none)
    #expect(host.toolServers?[server.serverID] != nil)
    #expect(host.toolServers?[server.serverID]?.retryID == nil)
    server.enabled = false
    #expect(PhoneToolServer(server).retryID == nil)
    server.enabled = true
    for state in [BNMcpServerState.ready, .needsLogin, .connecting, .off, .UNRECOGNIZED(123)] {
        server.state = state
        #expect(PhoneToolServer(server).retryID == nil)
    }
    server.state = .failed
    server.name = "docs\n"
    #expect(PhoneToolServer(server).retryID == nil)
    server.name = "docs"
    server.serverID = "invalid"
    #expect(PhoneToolServer(server).retryID == nil)
}

@MainActor @Test func a3676_oneCommandForOneLiveRowAndNeverForAReplacement() async throws {
    let folder = try PhoneTempFolder().make()
    let host = PhoneTestHost()
    let keys = MemoryDeviceKeys()
    let record = try await pairedRecord(host: host, keys: keys)
    try folder.records.save([record])
    let server = server76()
    var snapshot = phoneSnapshot(chatState: .running)
    snapshot.mcpServers = [server]
    await host.set(snapshot: snapshot)
    let model = PhoneModel(
        records: folder.records, pairing: folder.pairing, keys: keys, life: FakeLife(), names: FakeName(),
        colorFor: { _ in "#4ade80" }, build: "test", makeDialer: { _ in PhoneTestDialer(host: host) },
        hasTailnet: { true }, timing: phoneTestTiming)
    model.start()
    defer { Task { await model.stop(); folder.remove() } }
    func current() -> PhoneToolServer? { model.hosts.first?.toolServers?[server.serverID] }
    await phoneEventually("Failed server received") { current()?.state == .failed }
    let retry = PhoneHubRetry(model)
    let machines = PhoneRoot.workspacesValues(hosts: model.hosts, facts: [:], notificationsOff: false, now: Date()).machines
    let row = try #require(machines.first)
    let original = try #require(current())
    let target = try #require(retry.target(row, original))
    var disconnected = row
    disconnected.address = "other"
    retry.retry(target, on: disconnected)
    #expect(retry.sending == nil)
    try await host.pushHostEvent(.with { $0.mcpServerUpserted = server })
    await phoneEventually("New report for the same server") { current()?.retryID != original.retryID }
    retry.retry(target, on: row)
    #expect(retry.sending == nil)
    let updated = try #require(current())
    let fresh = try #require(retry.target(row, updated))
    retry.retry(fresh, on: row)
    retry.retry(fresh, on: row)
    #expect(retry.sending == fresh)
    // The test transport responds with Done. No server update has confirmed success.
    await phoneEventually("Unexpected reply is refused") { retry.refused == fresh && retry.sending == nil }
    #expect(retry.waiting == nil)
    let attempted = await host.commands.compactMap { body -> String? in
        if case .reconnectMcpServer(let request) = body { return request.serverID }
        return nil
    }
    #expect(attempted == [server.serverID])
    var changed = server
    changed.state = .ready
    changed.toolCount = 8
    try await host.pushHostEvent(.with { $0.mcpServerUpserted = changed })
    await phoneEventually("Confirmed count") { current()?.count == 8 }
    #expect(retry.target(row, original) == nil)
}
