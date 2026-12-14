import Foundation
import Testing
@testable import BastionKit

@Test func a3804_healthCanOnlySupplyItsOwnMemoryDuringItsMeasurementInterval() throws {
    var health = BNMachineHealth()
    health.os = "macos"
    health.nowMs = 2_000_000
    #expect(MachineMeterReading(health) == nil)
    health.memoryFreePercent = 100
    let reading = try #require(MachineMeterReading(health))
    #expect(reading.processor == nil && reading.memory == 0)
    let local = reading.at.addingTimeInterval(-15)
    let end = local.addingTimeInterval(Limits.hotSampleEvery)
    #expect(reading.schedule(from: local, offset: 15) == [local, end])
    #expect(reading.schedule(from: end, offset: 15).isEmpty)
    let almost = local.addingTimeInterval(-1)
    #expect(reading.schedule(from: almost, offset: 15) == [almost, local, end])
    health.memoryFreePercent = 101
    #expect(MachineMeterReading(health) == nil)
    health.memoryFreePercent = 0
    health.nowMs = .max
    #expect(MachineMeterReading(health) == nil)
}
