import BastionKit
import Foundation
import Testing
@testable import BastionMacUI

private struct Peer4647: TransportDialer {
    let wire = A923Host()
    let first: String
    let next = BastionID.make()

    init(first: String = BastionID.make()) { self.first = first }

    func dial() async throws -> any Transport {
        Link(peer: self, number: await wire.accept())
    }

    private struct Link: Transport {
        let peer: Peer4647
        let number: Int

        func send(_ frame: Data) async throws {
            // The first socket ends before a snapshot arrives. A welcome alone must publish readiness.
            if number == 1, case .message(let message) = try FrameCodec.decodeFromClient(frame),
               case .subscribe(let subscription) = message.body, subscription.stream == "host" { return }
            try await peer.wire.received(number, frame)
        }

        func receive() async throws -> Data? {
            guard let frame = await peer.wire.next(number) else { return nil }
            guard case .message(var message) = try FrameCodec.decodeFromHost(frame),
                  case .welcome = message.body else { return frame }
            let first = number == 1
            message.welcome.hostID = first ? peer.first : peer.next
            message.welcome.protocol = first ? Limits.protocolVersion : Limits.protocolVersionMin
            message.welcome.build = first ? "initial" : "changed"
            message.welcome.os = first ? "macos" : "linux"
            message.welcome.features = first ? ["terminals"] : []
            message.welcome.hostTimeMs = first ? UInt64(Date().timeIntervalSince1970 * 1000) : 0
            return try FrameCodec.encode(message)
        }

        func close() async { await peer.wire.cut(number) }
    }
}

@MainActor private final class Visits4647 {
    struct Ready: Equatable {
        let pin: String?
        let welcome: String
        let build: String
        let os: String
        let features: [String]
        let hasClock: Bool
        let version: UInt32?
        let generation: Int?
        let verified: Bool
        let failure: String?
    }

    private(set) var history: [Ready] = []
    private(set) var disconnected = false
    private var wasReady = false
    var acceptedOldReply: Bool?

    init(_ app: AppModel, id: String) {
        // Observe every render, including the one before continuations of a35Until can resume.
        app.followChanges { [weak self, weak app] in
            guard let self, let app, let host = app.hosts[id] else { return }
            if host.connectionState == .disconnected, !history.isEmpty { disconnected = true }
            guard host.connectionState == .ready else {
                wasReady = false
                return
            }
            let current = Ready(
                pin: host.record.firstHostID, welcome: host.welcomeHostID, build: host.welcomeBuild, os: host.welcomeOS,
                features: host.features, hasClock: host.verifiedClockOffset != nil,
                version: app.pairing.protocolVersion(ofHost: id), generation: app.dashboardGeneration(id),
                verified: LiveMachineTarget.resolve(id, in: app) != nil, failure: host.failure)
            if !wasReady || current != history.last { history.append(current) }
            wasReady = true
        }
    }
}

@MainActor private func a4647Record(in app: AppModel) throws -> HostRecord {
    var record = try #require(app.hosts["rec-box"]?.record)
    record.id = BastionID.make()
    record.deviceID = BastionID.make()
    record.name = "Studio"
    record.shortName = "studio"
    record.firstHostID = nil
    let file = HostRecordFile(url: app.config.hostsFile)
    try file.save(file.load() + [record])
    return record
}

@MainActor @Test func a4647_eachReadyRenderHasTheCurrentWelcomeEvenBeforeTheSnapshot() async throws {
    try await withFixApp { app, _ in
        let record = try a4647Record(in: app)
        let peer = Peer4647()
        let visits = Visits4647(app, id: record.id)
        app.dialer = { _ in peer }
        try await app.addHost(record)
        try await a35Until("a welcome without a snapshot") { app.dashboardGeneration(record.id) == 1 }
        let first = Visits4647.Ready(
            pin: peer.first, welcome: peer.first, build: "initial", os: "macos", features: ["terminals"],
            hasClock: true, version: Limits.protocolVersion, generation: 1, verified: true, failure: nil)
        #expect(visits.history == [first])
        #expect(app.hosts[record.id]?.state.epoch == nil)
        let session = VaultHostSession(app)
        session.select(record.id)
        #expect(session.accepts(record.id))
        await peer.wire.cut(1)
        try await a35Until("the next welcome and its own snapshot") {
            app.dashboardGeneration(record.id) == 2 && app.hosts[record.id]?.state.epoch != nil
        }
        let second = Visits4647.Ready(
            pin: peer.first, welcome: peer.next, build: "changed", os: "linux", features: [],
            hasClock: false, version: Limits.protocolVersionMin, generation: 2, verified: false, failure: nil)
        #expect(visits.disconnected)
        #expect(visits.history == [first, second])
        #expect(!session.accepts(record.id))
    }
}

@MainActor @Test func a4647_aLateReadCannotAuthorizeTheReplacementConnectionOfTheSameRecord() async throws {
    try await withFixApp { app, _ in
        let record = try a4647Record(in: app)
        let first = Peer4647()
        app.dialer = { _ in first }
        try await app.addHost(record)
        try await a35Until("the first paired Mac") { LiveMachineTarget.resolve(record.id, in: app) != nil }
        let old = try #require(app.hosts[record.id])
        let session = VaultHostSession(app)
        session.select(record.id)
        let visits = Visits4647(app, id: record.id)
        await first.wire.set { _ in .vault(BNVault()) }
        await first.wire.hold { if case .listVault = $0.body { true } else { false } }
        session.send(record.id, .listVault(BNListVault())) { reply in
            if case .success = reply { visits.acceptedOldReply = true }
            else { visits.acceptedOldReply = false }
        }
        try await a35Until("a pending read on the old connection") {
            await first.wire.commands.contains { if case .listVault = $0.command.body { true } else { false } }
        }
        let replacement = Peer4647(first: first.first)
        app.dialer = { _ in replacement }
        try await app.addHost(old.record)
        try await a35Until("new socket for the same pinned record") { app.dashboardGeneration(record.id) == 2 }
        await first.wire.release()
        try await a35Until("the previous read was retired") { visits.acceptedOldReply != nil }
        #expect(visits.acceptedOldReply == false)
        #expect(old.listener.isCancelled)
        let current = try #require(app.hosts[record.id])
        #expect(current.connection !== old.connection)
        #expect(current.record.firstHostID == first.first && current.welcomeHostID == replacement.first)
        #expect(current.failure == nil && !session.accepts(record.id))
        let fresh = try #require(LiveMachineTarget.resolve(record.id, in: app))
        #expect(fresh.connection === current.connection)
        let repeated = await replacement.wire.commands.contains {
            if case .listVault = $0.command.body { true } else { false }
        }
        #expect(!repeated)
    }
}
