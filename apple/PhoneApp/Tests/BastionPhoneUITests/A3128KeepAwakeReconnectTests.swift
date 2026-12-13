import Foundation
import Testing

@testable import BastionKit
@testable import BastionPhoneUI

/// The host sees the setting but its first reply never reaches the phone.
private struct A3128LostReply: Transport {
    let base: PhoneTestTransport

    func send(_ frame: Data) async throws {
        if case .message(let message) = try FrameCodec.decodeFromClient(frame),
            case .command(let command)? = message.body, case .setKeepAwake? = command.body
        {
            _ = try await base.host.answer(base.dial, message)
            return
        }
        try await base.send(frame)
    }

    func receive() async throws -> Data? { try await base.receive() }
    func close() async { await base.close() }
}

private struct A3128Dialer: TransportDialer {
    let host: PhoneTestHost
    var endpoint: URL? { phoneTestURL }

    func dial() async throws -> any Transport {
        let wire = PhoneTestWire()
        let dial = await host.accept(wire)
        let base = PhoneTestTransport(host: host, dial: dial, wire: wire)
        if dial == 1 { return A3128LostReply(base: base) }
        return base
    }
}

@MainActor
@Test func a3128_disconnectionAndRemovalDropKeepAwakeFromTheActualReconnectQueue() async throws {
    for removed in [false, true] {
        let host = PhoneTestHost()
        let keys = MemoryDeviceKeys()
        let record = try await pairedRecord(host: host, keys: keys)
        let credentials = KeyedCredentials(
            deviceID: record.deviceID, build: "test", hostRecordID: record.id, account: record.id, hostID: phoneTestHostID,
            hostKey: await host.publicKey, keys: keys, hasTailnet: { true })
        let connection = Connection(dialer: A3128Dialer(host: host), keyed: credentials, timing: phoneTestTiming)
        await connection.start()
        await phoneEventually("machine connected") { await connection.connectionVersion != nil }
        var mac = PhoneSample.charlot
        mac.recordID = record.id
        let store = PhoneMachineHealth { _, body in
            if case .readMachineHealth = body {
                var response = BNCommandResult()
                response.machineHealth.os = "macos"
                return response
            }
            return try await connection.run(body)
        }
        store.readAll([mac])
        await phoneEventually("initial health") { store.entry(record.id).keepAwake == .whileWorkRuns }
        store.setKeepAwake(.always, recordID: record.id, from: store.entry(record.id))
        await phoneEventually("the host got the command") {
            await host.commands.contains { if case .setKeepAwake = $0 { return true }; return false }
        }
        #expect(await connection.waitingCommands == 1)

        mac.link = .connecting
        store.follow(removed ? [] : [mac])
        await phoneEventually("the pending setting left the reconnect queue") { await connection.waitingCommands == 0 }
        #expect(!store.entry(record.id).busy)
        if removed {
            #expect(store.entries.isEmpty)
        } else {
            #expect(store.entry(record.id).actionError != nil)
        }

        await host.dropAll()
        await phoneEventually("the new connection subscribed") { await host.subscribes.filter { $0 == "host" }.count > 1 }
        // A subsequent reply proves earlier commands on this connection have been received.
        _ = try await connection.run(.readMachineHealth(BNReadMachineHealth()))
        let settings = await host.commands.compactMap { body -> BNKeepAwake? in
            guard case .setKeepAwake(let request) = body else { return nil }
            return request.keepAwake
        }
        #expect(settings == [.always])
        await connection.stop()
    }
}
