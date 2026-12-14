import Foundation
import SwiftUI
import Testing
@testable import BastionKit

private let a3695Now: UInt64 = 1_798_900_000_000
private let a3695Tick = UInt64(Limits.hotSampleEvery * 1_000)

private func a3695Sample(_ ago: UInt64, _ processor: UInt32?, _ memory: UInt32?, agents: UInt32? = nil) -> BNMachineLoadSample {
    .with {
        $0.atMs = a3695Now - ago
        $0.processes = 19
        if let processor { $0.processorPercent = processor }
        if let memory { $0.memoryPercent = memory }
        if let agents { $0.agents = agents }
    }
}

private func a3695Series(_ samples: [BNMachineLoadSample]) throws -> MachineLoadSeries {
    try #require(MachineLoadSeries(.with { $0.measuredMs = a3695Now; $0.samples = samples }))
}

@Test func a3695_gapsBreakEachMetricSeparatelyAndKeepMeasuredZeroes() throws {
    let series = try a3695Series([
        a3695Sample(5 * a3695Tick, nil, 56),
        a3695Sample(4 * a3695Tick, 0, 60),
        a3695Sample(3 * a3695Tick, 20, nil),
        a3695Sample(2 * a3695Tick, nil, 74),
        a3695Sample(0, 5, 65)
    ])
    let chart = MachineLoadChartState(series)
    let window = try #require(chart.window)
    let cpu = MachineLoadChartState.runs(window.buckets, \.processor)
    let memory = MachineLoadChartState.runs(window.buckets, \.memory)
    #expect(cpu.map(\.count) == [2, 1] && cpu.first?.first?.y == 1)
    #expect(memory.map(\.count) == [2, 1, 1])
    #expect(window.total.processorCount == 3 && window.total.memoryCount == 4 && window.total.count == 5)
    let details = MachineLoadChartState.detail(window.total).joined(separator: " ")
    #expect(details.contains("19 processes") && details.contains("Agent count unavailable"))
    #expect(details.contains(MachineLoadChartState.time(a3695Now)))
}

@Test func a3695_keyboardAndPointerCanInspectEmptyIntervalsWithoutInventingValues() throws {
    let series = try a3695Series([a3695Sample(a3695Tick, nil, 0, agents: 0)])
    var chart = MachineLoadChartState(series)
    let window = try #require(chart.window)
    let last = window.buckets.count - 1
    #expect(chart.index == last - 1)
    let sample = MachineLoadChartState.detail(window.buckets[last - 1]).joined(separator: " ")
    #expect(sample.contains("Processor Unavailable") && sample.contains("Memory 0%") && sample.contains("0 active agent turns"))
    chart.move(1)
    chart.move(1)
    #expect(chart.index == last)
    let gap = MachineLoadChartState.detail(window.buckets[last]).joined(separator: " ")
    #expect(gap.contains("No observations") && !gap.contains("%") && !gap.contains("processes"))
    chart.inspect(-1, width: 300)
    chart.move(-1)
    #expect(chart.index == 0)
    chart.inspect(300, width: 300)
    #expect(chart.index == last)
    chart.inspect(nil, width: 300)
    #expect(chart.index == last - 1)
    chart.inspect(.infinity, width: 0)
    #expect(chart.selection == nil)
}

@Test func a3695_pagingAndPeriodChangesRespectReportTimeAndResetThePoint() throws {
    let span = MachineLoadSeries.Period.hour.seconds * 1_000
    let series = try a3695Series([a3695Sample(span, nil, 51), a3695Sample(0, 44, nil)])
    var chart = MachineLoadChartState(series)
    chart.inspect(0, width: 300)
    #expect(chart.window?.hasEarlier == true)
    chart.show(.hour, earlier: 1)
    #expect(chart.selection == nil && chart.earlier == 1)
    #expect(chart.window?.total.endMs == a3695Now - span && chart.window?.hasEarlier == false)
    chart.show(.hour, earlier: 2)
    #expect(chart.earlier == 1)
    chart.show(.hour, earlier: -1)
    #expect(chart.earlier == 1)
    for period in MachineLoadSeries.Period.allCases {
        chart.show(period)
        #expect(chart.earlier == 0 && chart.window?.total.endMs == a3695Now)
        #expect(chart.window?.total.startMs == a3695Now - period.seconds * 1_000)
    }
    chart = MachineLoadChartState(try a3695Series([]))
    #expect(chart.period == .hour && chart.selection == nil && chart.window?.total.count == 0)
    #expect(MachineLoadChartState.measure(nil, count: 0) == "Unavailable")
}

@MainActor @Test func a3695_sharedViewUsesBothThemeColorsWithASparseSeries() throws {
    let data = try a3695Series([a3695Sample(0, nil, 47)])
    let view = MachineLoadChart(series: data, processor: .blue, memory: .orange)
    for scheme in [ColorScheme.light, .dark] {
        let renderer = ImageRenderer(content: view.frame(width: 300).environment(\.colorScheme, scheme))
        let image = try #require(renderer.cgImage)
        #expect(image.width == 300 && image.height > 0)
    }
}
