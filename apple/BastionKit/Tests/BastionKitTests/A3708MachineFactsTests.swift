import Foundation
import Testing
@testable import BastionKit

private func reported08() -> BNMachineFacts {
    var report = BNMachineFacts()
    report.measuredMs = 1_798_000_000_000
    report.modelIdentifier = "MacBookPro18,3"
    report.processor = "Apple M1 Pro"
    report.physicalCores = 8
    report.memoryBytes = 17_179_869_184
    report.osVersion = "26.1"
    return report
}

@Test func a3708_knownHardwareAndPowerAreIndependent() throws {
    var report = reported08()
    let machine = try #require(MachineFacts(report))
    #expect(machine.hardware?.contains("MacBookPro18,3 · Apple M1 Pro · 8 cores") == true)
    #expect(machine.hardware?.contains("16") == true)
    #expect(machine.system == "macOS 26.1")
    #expect(machine.engine == nil)
    #expect(MachineFacts(report, engine: "invalid/detail")?.engine == nil)
    #expect(machine.onBattery == nil && machine.power == nil)
    #expect(machine.measured.timeIntervalSince1970 == 1_798_000_000)
    report = BNMachineFacts()
    report.measuredMs = 1
    #expect(MachineFacts(report) == nil)
    report.batteryPercent = 0
    #expect(MachineFacts(report)?.power == "0% charge")
    #expect(MachineFacts(report)?.hardware == nil)
    report.onBattery = false
    #expect(MachineFacts(report)?.power == "Plugged in · 0% charge")
    report.onBattery = true
    #expect(MachineFacts(report)?.power?.contains("Plug it in") == true)
}

@Test func a3708_rejectUntrustedLabelsClocksAndCounts() {
    var report = reported08()
    report.batteryPercent = 101
    #expect(MachineFacts(report) == nil)
    report = reported08()
    for name in ["/private", "invalid\nmodel", "Mac0,3\u{202e}", String(repeating: "M", count: Limits.deviceNameMax) + "ac1,0"] {
        report.modelIdentifier = name
        #expect(MachineFacts(report) == nil)
    }
    report = reported08()
    report.processor = String(repeating: "X", count: Limits.deviceNameMax + 1)
    #expect(MachineFacts(report) == nil)
    report = reported08()
    report.osVersion = "26.1."
    #expect(MachineFacts(report) == nil)
    report = reported08()
    report.memoryBytes = .max
    #expect(MachineFacts(report) == nil)
    report = reported08()
    report.measuredMs = .max
    #expect(MachineFacts(report) == nil)
    report.measuredMs = 0
    #expect(MachineFacts(report) == nil)
}

private actor FactsHost08: TransportDialer {
    let id = BastionID.make()
    let version: UInt32
    private(set) var count = 0

    init(_ version: UInt32) { self.version = version }
    func dial() -> any Transport { Wire(host: self) }
    private func answer(_ id: String) -> BNCommandResult {
        count += 1
        var response = BNCommandResult()
        response.commandID = id
        switch count {
        case 1:
            response.error.code = .failedPrecondition
            response.error.message = "unsafe host detail"
        case 2:
            response.machineFacts = BNMachineFacts()
        default:
            response.machineFacts = reported08()
        }
        return response
    }

    private struct Wire: Transport {
        let host: FactsHost08
        let inbound = AsyncStream<Data>.makeStream()
        func receive() async throws -> Data? {
            var stream = inbound.stream.makeAsyncIterator()
            return await stream.next()
        }
        func close() async { inbound.continuation.finish() }
        func send(_ frame: Data) async throws {
            guard case .message(let packet) = try FrameCodec.decodeFromClient(frame) else { return }
            var reply = BNHostMessage()
            switch packet.body {
            case .hello:
                reply.welcome.protocol = host.version
                reply.welcome.hostID = host.id
                reply.welcome.build = "v14"
            case .ping(let ping): reply.pong.nonce = ping.nonce
            case .command(let command):
                guard case .readMachineFacts = command.body else {
                    Issue.record("Only a Mac details read is expected")
                    inbound.continuation.finish()
                    return
                }
                reply.commandResult = await host.answer(command.commandID)
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(reply))
        }
    }
}

@Test(arguments: [UInt32(1), Limits.protocolVersion])
func a3708_exactMacAndVersionAreRequiredForTheReading(_ version: UInt32) async throws {
    let host = FactsHost08(version)
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) {
        try await client.machineFacts(generation: generation, expectedHostID: "different")
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.machineFacts(generation: generation - 1, expectedHostID: host.id)
    }
    #expect(await host.count == 0)
    if version == 1 {
        await #expect(throws: CommandError.self) {
            try await client.machineFacts(generation: generation, expectedHostID: host.id)
        }
        #expect(await host.count == 0)
        return
    }
    await #expect(throws: CommandError(code: .failedPrecondition, message: "This Mac could not report its details.")) {
        try await client.machineFacts(generation: generation, expectedHostID: host.id)
    }
    await #expect(throws: CommandError.self) {
        try await client.machineFacts(generation: generation, expectedHostID: host.id)
    }
    let facts = try await client.machineFacts(generation: generation, expectedHostID: host.id)
    #expect(facts == MachineFacts(reported08(), engine: "v14"))
    #expect(await host.count == 3)
}
