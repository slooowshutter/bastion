import Foundation
import Testing
@testable import BastionKit

private let now4322: UInt64 = 1_798_900_000_000
private let tick4322 = UInt64(Limits.hotSampleEvery * 1_000)

private func sample4322(_ ago: UInt64, _ cpu: UInt32?, _ memory: UInt32?) -> BNMachineLoadSample {
    .with {
        $0.atMs = now4322 - ago
        $0.processes = 1
        if let cpu { $0.processorPercent = cpu }
        if let memory { $0.memoryPercent = memory }
    }
}

private func chart4322(_ samples: [BNMachineLoadSample]) throws -> MachineLoadChartState {
    let series = try #require(MachineLoadSeries(.with {
        $0.measuredMs = now4322
        $0.samples = samples
    }))
    return MachineLoadChartState(series)
}

@Test func a4322_summaryFollowsThePeriodAcrossGapsAndKeepsTheFirstTiedPeak() throws {
    let hour = MachineLoadSeries.Period.hour.seconds * 1_000
    let boundary = sample4322(hour, 98, 42)
    let first = sample4322(4 * tick4322, nil, 0)
    let peak = sample4322(3 * tick4322, 87, nil)
    let last = sample4322(0, nil, 61)
    var chart = try chart4322([
        sample4322(hour + tick4322, nil, nil), boundary, first, peak, sample4322(2 * tick4322, 87, nil), last
    ])
    let current = try #require(chart.window)
    #expect(current.peakProcessor == peak)
    #expect(current.firstMemory == first && current.lastMemory == last)
    let summary = try #require(MachineLoadChartState.summary(current))
    #expect(summary.contains("87% at \(MachineLoadChartState.time(peak.atMs))"))
    #expect(summary.contains("0% at \(MachineLoadChartState.time(first.atMs))"))
    #expect(summary.contains("61% at \(MachineLoadChartState.time(last.atMs))"))
    chart.inspect(0, width: 300)
    let inspected = try #require(chart.window)
    #expect(MachineLoadChartState.summary(inspected) == summary)

    chart.show(.hour, earlier: 1)
    let earlier = try #require(chart.window)
    #expect(earlier.peakProcessor == boundary)
    #expect(earlier.firstMemory == boundary && earlier.lastMemory == boundary)
}

@Test func a4322_individualSpikeSurvivesHourlyAveraging() throws {
    let spike = sample4322(tick4322, 96, nil)
    var chart = try chart4322([
        sample4322(3 * tick4322, nil, nil), sample4322(2 * tick4322, 0, nil), spike, sample4322(0, 0, nil)
    ])
    chart.show(.day)
    let day = try #require(chart.window)
    #expect(day.buckets.last?.processor == 32 && day.total.processor == 32)
    #expect(day.peakProcessor == spike)
    let summary = try #require(MachineLoadChartState.summary(day))
    #expect(summary.contains("96%") && !summary.contains("memory"))
}

@Test func a4322_zeroAndMissingMeasurementsStayDistinct() throws {
    let unknown = sample4322(0, nil, nil)
    for samples in [[], [unknown]] {
        let chart = try chart4322(samples)
        let window = try #require(chart.window)
        #expect(MachineLoadChartState.summary(window) == nil)
    }
    let memory = sample4322(tick4322, nil, 0)
    let chart = try chart4322([memory, unknown])
    let window = try #require(chart.window)
    let text = try #require(MachineLoadChartState.summary(window))
    #expect(text == "The only memory reading this period was 0% at \(MachineLoadChartState.time(memory.atMs)).")

    let cpu = sample4322(0, 0, nil)
    let cpuChart = try chart4322([sample4322(tick4322, nil, nil), cpu])
    let cpuWindow = try #require(cpuChart.window)
    #expect(cpuWindow.peakProcessor == cpu)
    #expect(MachineLoadChartState.summary(cpuWindow)?.contains("0%") == true)
}
