import Foundation
import Testing
@testable import BastionKit

private func row62(_ name: String, _ amount: Double) -> UsageRowValue {
    var row = UsageRowValue(keys: [name])
    row.costUsd = amount
    return row
}

@Test func a3562_sortByCostAndPreserveUnknownsWithoutInventingFreeUsage() throws {
    let rows = (1...9).map { row62("w\($0)", Double($0)) }
    let full = WorkspaceSpend(rows: rows, cut: false)
    #expect(full.total == 45)
    #expect(!full.partial)
    #expect(full.parts.compactMap(\.workspaceID) == ["w9", "w8", "w7", "w6", "w5", "w4"])
    let others = try #require(full.parts.last)
    #expect(others.count == 3 && others.amount == 6 && others.workspaceID == nil)
    #expect(WorkspaceSpend(rows: Array(rows.prefix(7)), cut: false).parts.allSatisfy { $0.count == 1 })
    let baseline = WorkspaceSpend(rows: [row62("prior", 30)], cut: false)
    #expect(full.change(from: baseline) == 0.5)
    let cut = WorkspaceSpend(rows: rows, cut: true)
    #expect(cut.total == full.total && full.change(from: cut) == nil)
    let mixed = WorkspaceSpend(rows: rows + [row62("unknown", 0)], cut: false)
    #expect(mixed.partial && mixed.total == full.total && mixed.change(from: baseline) == nil)
    #expect(WorkspaceSpend(rows: [row62("unknown", 0)], cut: false).total == nil)
    #expect(WorkspaceSpend.dollars(0.001) == "<$0.01")
    #expect(WorkspaceSpend.dollars(0) == "Not reported")
    for value in [Double.nan, .infinity, -1.0] {
        #expect(WorkspaceSpend(rows: rows + [row62("bad", value)], cut: false).total == nil)
    }
    #expect(WorkspaceSpend(rows: rows + rows, cut: false).total == nil)
    #expect(WorkspaceSpend(rows: [row62("a", .greatestFiniteMagnitude), row62("b", .greatestFiniteMagnitude)], cut: false).total == nil)
    let tiny = WorkspaceSpend(rows: [row62("only", .leastNonzeroMagnitude)], cut: false)
    #expect(full.change(from: tiny) == nil)
}

@Test func a3562_compareOnlyEquivalentPeriods() throws {
    let paris = try #require(TimeZone(identifier: "Europe/Paris"))
    var calendar = Calendar(identifier: .iso8601)
    calendar.timeZone = paris
    func ms(_ day: Int, _ hour: Int) throws -> UInt64 {
        let date = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour)))
        return UInt64(date.timeIntervalSince1970 * 1000)
    }
    let today = try ms(29, 0)..<ms(29, 14)
    let yesterday = try ms(28, 0)..<ms(28, 14)
    #expect(WorkspaceSpend.previous(today, relativeTo: .previousDay, in: paris) == yesterday)
    let missingHour = try ms(30, 0)..<ms(30, 2)
    #expect(WorkspaceSpend.previous(missingHour, relativeTo: .previousDay, in: paris) == nil)
    let week = try ms(23, 0)..<ms(29, 23)
    let previous = try ms(16, 0)..<ms(22, 23)
    #expect(WorkspaceSpend.previous(week, relativeTo: .previousWeek, in: paris) == previous)
    #expect(WorkspaceSpend.previous(100..<150, relativeTo: .rolling, in: paris) == 50..<100)
    #expect(WorkspaceSpend.previous(10..<100, relativeTo: .rolling, in: paris) == nil)
    #expect(WorkspaceSpend.previous(1..<1, relativeTo: .previousDay, in: paris) == nil)
}
