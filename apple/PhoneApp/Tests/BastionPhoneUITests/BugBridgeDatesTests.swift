import Foundation
import Testing
@testable import BastionPhoneUI

@Suite("Bug BridgeDates")
struct BugBridgeDatesTests {
    // A time with no zone was dropped, and a plain date was read as midnight UTC (the day before, west of UTC).
    @Test func bug_dates_without_zone_are_read_in_the_phone_zone() throws {
        let parts: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute]
        let time = try #require(BridgeDates.parse("2026-12-12T09:00:00"))
        let c = Calendar.current.dateComponents(parts, from: time)
        #expect([c.year, c.month, c.day, c.hour, c.minute] == [2026, 12, 12, 9, 0])
        let short = try #require(BridgeDates.parse("2026-12-12T09:30"))
        #expect(Calendar.current.dateComponents(parts, from: short).minute == 30)
        let day = try #require(BridgeDates.parse("2026-12-12"))
        let d = Calendar.current.dateComponents(parts, from: day)
        #expect([d.year, d.month, d.day, d.hour] == [2026, 12, 12, 0])
        #expect(BridgeDates.parse("2026-12-12T09:00:00Z")?.timeIntervalSince1970 == 1_797_066_000)
        #expect(BridgeDates.parse("garbage") == nil)
    }
}
