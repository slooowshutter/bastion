import Foundation
import SwiftUI
import Testing
@testable import BastionKit

private let now4632: UInt64 = 1_798_900_000_000
private let tick4632 = UInt64(Limits.hotSampleEvery * 1_000)
private let hour4632 = MachineLoadSeries.Period.hour.seconds * 1_000

private func sample4632(_ ago: UInt64, cpu: UInt32?, memory: UInt32?, processes: UInt32, turns: UInt32? = nil) -> BNMachineLoadSample {
    .with {
        $0.atMs = now4632 - ago
        $0.processes = processes
        if let cpu { $0.processorPercent = cpu }
        if let memory { $0.memoryPercent = memory }
        if let turns { $0.agents = turns }
    }
}

private func series4632(_ samples: [BNMachineLoadSample]) throws -> MachineLoadSeries {
    try #require(MachineLoadSeries(.with {
        $0.measuredMs = now4632
        $0.samples = samples
    }))
}

@Test func a4632_inspectionUsesTheFirstTiedReadingWithItsOwnTimeAndCounts() throws {
    let peak = sample4632(hour4632, cpu: 93, memory: nil, processes: 2)
    let low = sample4632(3 * tick4632, cpu: nil, memory: 0, processes: 1, turns: 0)
    let high = sample4632(2 * tick4632, cpu: 44, memory: 89, processes: 7, turns: 1)
    let again = sample4632(tick4632, cpu: 93, memory: 89, processes: 10, turns: 4)
    let last = sample4632(0, cpu: 11, memory: 0, processes: 13)
    var chart = MachineLoadChartState(try series4632([peak, low, high, again, last]))
    chart.show(.day)
    let window = try #require(chart.window)
    let summary = MachineLoadChartState.summary(window)
    let end = try #require(window.buckets.indices.last)
    chart.inspect(.cpuPeak)
    #expect(chart.selection == end - 1)
    #expect(chart.details.contains("CPU peak · Reading at \(MachineLoadChartState.time(peak.atMs))"))
    #expect(chart.details.contains("CPU estimate 93% · Memory Unavailable"))
    #expect(chart.details.contains("2 processes · Agent count unavailable"))
    chart.inspect(.memoryHigh)
    #expect(chart.selection == end && window.buckets[end].last == last)
    #expect(chart.details.contains("Memory high · Reading at \(MachineLoadChartState.time(high.atMs))"))
    #expect(chart.details.contains("CPU estimate 44% · Memory 89%"))
    #expect(chart.details.contains("7 processes · 1 active agent turn"))
    chart.inspect(.memoryLow)
    #expect(chart.details.contains("Memory low · Reading at \(MachineLoadChartState.time(low.atMs))"))
    #expect(chart.details.contains("CPU estimate Unavailable · Memory 0%"))
    #expect(chart.details.contains("1 process · 0 active agent turns"))
    #expect(MachineLoadChartState.summary(window) == summary)
}

@Test func a4632_graphAndWindowChangesRetireExactInspection() throws {
    let older = sample4632(hour4632, cpu: 95, memory: nil, processes: 8)
    let current = sample4632(2 * tick4632, cpu: 0, memory: 61, processes: 9, turns: 2)
    let samples = [older, current]
    var chart = MachineLoadChartState(try series4632(samples))
    chart.inspect(.cpuPeak)
    #expect(chart.details.contains("CPU estimate 0% · Memory 61%"))
    chart.move(1)
    #expect(chart.reading == nil && chart.details.contains("No observations in this interval."))
    chart.inspect(.memoryHigh)
    chart.inspect(0, width: 300)
    #expect(chart.reading == nil && chart.selection == 0)
    chart.inspect(.memoryLow)
    chart.show(.hour, earlier: 1)
    #expect(chart.reading == nil && chart.selection == nil)
    chart.inspect(.memoryLow)
    #expect(chart.reading == nil)
    chart.inspect(.cpuPeak)
    #expect(chart.details.contains("CPU estimate 95% · Memory Unavailable"))
    chart.show(.week)
    #expect(chart.reading == nil && chart.selection == nil)
    chart.inspect(.memoryHigh)
    let refresh = try series4632(samples)
    #expect(refresh == chart.series && refresh.reportID != chart.series.reportID)
    chart = MachineLoadChartState(refresh)
    #expect(chart.reading == nil && chart.period == .hour && chart.selection == nil)
}

@MainActor @Test func a4632_unavailableMetricsOfferNoInspectionAndAllControlsFitANarrowChart() throws {
    for readings in [[], [sample4632(0, cpu: nil, memory: nil, processes: 3)]] {
        var chart = MachineLoadChartState(try series4632(readings))
        let details = chart.details
        for choice in MachineLoadChartState.Reading.allCases {
            chart.inspect(choice)
            #expect(chart.details == details && chart.reading == nil && chart.selection == nil)
        }
    }
    let data = try series4632([sample4632(0, cpu: 0, memory: 54, processes: 3)])
    let chart = MachineLoadChart(series: data, processor: .blue, memory: .orange)
    let renderer = ImageRenderer(content: chart.frame(width: 300).environment(\.dynamicTypeSize, .accessibility1))
    let image = try #require(renderer.cgImage)
    #expect(image.width == 300 && image.height > 0)
}
