import Foundation
import Testing
@testable import BastionKit

private let day94 = UInt64(MachineLoadSeries.Period.day.seconds * 1_000)
private let hour94 = UInt64(MachineLoadSeries.Period.hour.seconds * 1_000)
private let step94 = UInt64(Limits.hotSampleEvery * 1_000)
private let now94 = UInt64(Limits.machineLoadHistory * 1_000) * 2

private func sample94(_ age: UInt64, _ cpu: UInt32?, _ memory: UInt32?) -> BNMachineLoadSample {
    var sample = BNMachineLoadSample()
    sample.atMs = now94 - age
    sample.processes = 11
    if let cpu { sample.processorPercent = cpu }
    if let memory { sample.memoryPercent = memory }
    return sample
}

private func history94(_ samples: [BNMachineLoadSample]) -> BNMachineLoad {
    var reply = BNMachineLoad()
    reply.measuredMs = now94
    reply.samples = samples
    return reply
}

@Test func a3694_windowIsAnchoredInHostTimeWithAnInclusiveUpperBound() throws {
    let report = history94([
        sample94(day94, 12, 31), sample94(hour94, 0, nil), sample94(step94 * 2, nil, nil),
        sample94(step94, 100, nil), sample94(0, 0, 50)
    ])
    let series = try #require(MachineLoadSeries(report))
    let hour = try #require(series.window(.hour))
    #expect(hour.total.count == 3 && hour.hasEarlier)
    #expect(hour.total.processorCount == 2 && hour.total.memoryCount == 1)
    #expect(hour.total.processor == 50 && hour.total.memory == 50)
    #expect(hour.total.last == report.samples.last)
    #expect(hour.buckets.last?.processor == 0)
    #expect(hour.buckets.dropLast().last?.processor == 100)
    #expect(hour.buckets.first?.count == 0 && hour.buckets.first?.processor == nil)
    #expect(hour.buckets.dropLast(2).last?.count == 1 && hour.buckets.dropLast(2).last?.memory == nil)
    #expect(series.window(.hour, earlier: 1)?.total.processor == 0)
    #expect(series.window(.day)?.total.processor == 33)
    #expect(series.window(.day, earlier: 1)?.total.count == 1)
    #expect(series.window(.day, earlier: 1)?.hasEarlier == false)
    #expect(series.window(.day, earlier: 2) == nil)
    #expect(series.window(.week)?.total.count == 5 && series.window(.month)?.total.count == 5)
    #expect(series.window(.day, earlier: -1) == nil)
    #expect(series.window(.hour, earlier: Int.max) == nil)
}

@Test func a3694_onlyOrderedValidReportsForThisEngineWindowAreAccepted() throws {
    let one = sample94(0, nil, nil)
    var broken = one
    broken.processes = 0
    var future = one
    future.atMs += 1
    let invalid = [[one, one], [broken], [future], [one, sample94(step94, 0, nil)], [sample94(0, 101, nil)],
                   [sample94(0, nil, 101)], [sample94(step94 - 1, nil, nil), one], [sample94(now94 / 2, nil, nil)]]
    for samples in invalid { #expect(MachineLoadSeries(history94(samples)) == nil) }
    var empty = history94([])
    let series = try #require(MachineLoadSeries(empty))
    #expect(series.window(.month)?.total.processor == nil)
    empty.measuredMs = UInt64.max
    #expect(MachineLoadSeries(empty) == nil)
    empty.measuredMs = 0
    #expect(MachineLoadSeries(empty) == nil)
}

private actor LoadHost94: TransportDialer {
    let id = BastionID.make()
    let version: UInt32
    private(set) var count = 0

    init(_ version: UInt32) { self.version = version }
    func dial() -> any Transport { Wire(host: self) }
    func report() -> BNMachineLoad {
        count += 1
        return history94([sample94(0, count == 1 ? 101 : 24, 50)])
    }

    private struct Wire: Transport {
        let host: LoadHost94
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
            case .ping(let ping): reply.pong.nonce = ping.nonce
            case .command(let command):
                guard case .readMachineLoad = command.body else {
                    Issue.record("Only a load read is expected")
                    inbound.continuation.finish()
                    return
                }
                reply.commandResult.commandID = command.commandID
                reply.commandResult.machineLoad = await host.report()
            default: return
            }
            inbound.continuation.yield(try FrameCodec.encode(reply))
        }
    }
}

@Test(arguments: [UInt32(1), Limits.protocolVersion])
func a3694_onlyTheExactCurrentMachineCanStartARead(_ version: UInt32) async throws {
    let host = LoadHost94(version)
    let client = Connection(dialer: host, credentials: Credentials(deviceID: BastionID.make(), token: "", build: "fixture"))
    await client.start()
    defer { Task { await client.stop() } }
    let generation = try await ready91(client)
    await #expect(throws: ConnectionError.stopped) {
        try await client.machineLoad(generation: generation, expectedHostID: "different")
    }
    await #expect(throws: ConnectionError.stopped) {
        try await client.machineLoad(generation: generation - 1, expectedHostID: host.id)
    }
    #expect(await host.count == 0)
    await #expect(throws: CommandError.self) {
        try await client.machineLoad(generation: generation, expectedHostID: host.id)
    }
    if version == 1 {
        #expect(await host.count == 0)
    } else {
        let value = try await client.machineLoad(generation: generation, expectedHostID: host.id)
        #expect(value.window(.hour)?.total.processor == 24)
        #expect(await host.count == 2)
    }
}
