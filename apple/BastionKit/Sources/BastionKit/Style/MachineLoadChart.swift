import Foundation
import SwiftUI

struct MachineLoadChartState {
    typealias Period = MachineLoadSeries.Period
    typealias Bucket = MachineLoadSeries.Bucket

    enum Reading: String, CaseIterable {
        case cpuPeak, memoryHigh, memoryLow

        var title: String {
            switch self {
            case .cpuPeak: "CPU peak"
            case .memoryHigh: "Memory high"
            case .memoryLow: "Memory low"
            }
        }

        func sample(in window: MachineLoadSeries.Window) -> BNMachineLoadSample? {
            switch self {
            case .cpuPeak: window.peakProcessor
            case .memoryHigh: window.highMemory
            case .memoryLow: window.lowMemory
            }
        }
    }

    let series: MachineLoadSeries
    private(set) var period = Period.hour
    private(set) var earlier = 0
    private(set) var window: MachineLoadSeries.Window?
    private(set) var selection: Int?
    private(set) var reading: Reading?

    init(_ series: MachineLoadSeries) {
        self.series = series
        window = series.window(.hour)
    }

    mutating func show(_ period: Period, earlier: Int = 0) {
        guard let next = series.window(period, earlier: earlier) else { return }
        self.period = period
        self.earlier = earlier
        window = next
        selection = nil
        reading = nil
    }

    var index: Int? {
        selection ?? window?.buckets.lastIndex(where: { $0.count > 0 }) ?? window?.buckets.indices.last
    }

    mutating func move(_ step: Int) {
        guard let index, let window else { return }
        let next = index.addingReportingOverflow(step)
        guard !next.overflow, window.buckets.indices.contains(next.partialValue) else { return }
        selection = next.partialValue
        reading = nil
    }

    mutating func inspect(_ choice: Reading) {
        guard let window, let sample = choice.sample(in: window),
              let bucket = window.buckets.firstIndex(where: { $0.startMs < sample.atMs && sample.atMs <= $0.endMs }) else { return }
        selection = bucket
        reading = choice
    }

    mutating func inspect(_ position: CGFloat?, width: CGFloat) {
        reading = nil
        guard let position, position.isFinite, width.isFinite, width > 0,
              let count = window?.buckets.count, count > 0 else {
            selection = nil
            return
        }
        let fraction = min(1, max(0, position / width))
        selection = min(count - 1, Int(fraction * CGFloat(count)))
    }

    // Break the line independently for each metric, even when the other was measured.
    static func runs(_ buckets: [Bucket], _ value: KeyPath<Bucket, Int?>) -> [[CGPoint]] {
        var result: [[CGPoint]] = []
        var line: [CGPoint] = []
        for (i, bucket) in buckets.enumerated() {
            if let percent = bucket[keyPath: value] {
                line.append(CGPoint(x: (CGFloat(i) + 0.5) / CGFloat(buckets.count), y: 1 - CGFloat(percent) / 100))
            } else if !line.isEmpty {
                result.append(line)
                line = []
            }
        }
        if !line.isEmpty { result.append(line) }
        return result
    }

    static func time(_ milliseconds: UInt64) -> String {
        let date = Date(timeIntervalSince1970: Double(milliseconds) / 1_000)
        let zone = TimeZone.autoupdatingCurrent
        return date.formatted(date: .abbreviated, time: .standard) + " " + (zone.abbreviation(for: date) ?? zone.identifier)
    }

    static func measure(_ value: Int?, count: Int) -> String {
        guard let value else { return "Unavailable" }
        return "\(value)% · \(count.formatted()) \(count == 1 ? "reading" : "readings")"
    }

    static func observations(_ count: Int) -> String {
        count == 1 ? "1 observation" : "\(count.formatted()) observations"
    }

    static func summary(_ window: MachineLoadSeries.Window) -> String? {
        var lines: [String] = []
        if let peak = window.peakProcessor {
            lines.append("The highest CPU estimate this period was \(peak.processorPercent)% at \(time(peak.atMs)).")
        }
        if let first = window.firstMemory, let last = window.lastMemory {
            let start = "\(first.memoryPercent)% at \(time(first.atMs))"
            if first.atMs == last.atMs {
                lines.append("The only memory reading this period was \(start).")
            } else {
                lines.append("The first memory reading was \(start) and the last was \(last.memoryPercent)% at \(time(last.atMs)).")
            }
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    private static func counts(_ sample: BNMachineLoadSample) -> String {
        let processes = sample.processes == 1 ? "1 process" : "\(sample.processes.formatted()) processes"
        let turns = sample.agents == 1 ? "1 active agent turn" : "\(sample.agents.formatted()) active agent turns"
        return "\(processes) · \(sample.hasAgents ? turns : "Agent count unavailable")"
    }

    static func observation(_ choice: Reading, sample: BNMachineLoadSample) -> [String] {
        let cpu = sample.hasProcessorPercent ? "\(sample.processorPercent)%" : "Unavailable"
        let memory = sample.hasMemoryPercent ? "\(sample.memoryPercent)%" : "Unavailable"
        return [
            "\(choice.title) · Reading at \(time(sample.atMs))",
            "CPU estimate \(cpu) · Memory \(memory)",
            counts(sample)
        ]
    }

    var details: [String] {
        guard let window, let index else { return [] }
        if let reading, let sample = reading.sample(in: window) {
            return Self.observation(reading, sample: sample)
        }
        return Self.detail(window.buckets[index], readAt: series.measuredMs)
    }

    static func detail(_ bucket: Bucket, readAt: UInt64? = nil) -> [String] {
        let interval = "\(time(bucket.startMs)) – \(time(bucket.endMs))"
        guard let last = bucket.last else { return [interval, "No observations in this interval."] }
        var age = ""
        if let readAt, readAt > last.atMs {
            let elapsed = Duration.milliseconds(readAt - last.atMs).formatted(.units(width: .abbreviated))
            age = " (\(elapsed) before the report)"
        }
        return [
            interval,
            "Processor \(measure(bucket.processor, count: bucket.processorCount))",
            "Memory \(measure(bucket.memory, count: bucket.memoryCount))",
            "Last reading at \(time(last.atMs))\(age) · \(counts(last))"
        ]
    }
}

/// A snapshot of one host. Its reporting clock anchors each range.
public struct MachineLoadChart: View {
    private typealias Display = MachineLoadChartState
    private let series: MachineLoadSeries
    private let processor: Color
    private let memory: Color
    @State private var display: MachineLoadChartState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(series: MachineLoadSeries, processor: Color, memory: Color) {
        self.series = series
        self.processor = processor
        self.memory = memory
        _display = State(initialValue: MachineLoadChartState(series))
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if display.series.reportID == series.reportID, let window = display.window, let index = display.index {
                ViewThatFits(in: .horizontal) {
                    HStack { periods }.fixedSize()
                    VStack(alignment: .leading) { periods }
                }
                HStack {
                    Button("Earlier") { display.show(display.period, earlier: display.earlier + 1) }
                        .disabled(!window.hasEarlier)
                        .accessibilityIdentifier("machine.load.earlier")
                    Spacer(minLength: 0)
                    Button("Later") { display.show(display.period, earlier: display.earlier - 1) }
                        .disabled(display.earlier == 0)
                        .accessibilityIdentifier("machine.load.later")
                }
                Text(verbatim: "\(Display.time(window.total.startMs)) – \(Display.time(window.total.endMs))")
                    .font(.subheadline).monospacedDigit()
                Text(verbatim: "Averages · \(Display.observations(window.total.count))").font(.headline)
                legend(window.total)
                let detail = display.details
                graph(window.buckets, index: index)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Machine load by interval")
                    .accessibilityValue(Text(verbatim: detail.joined(separator: ". ")))
                    .accessibilityHint("Adjust to inspect an earlier or later interval.")
                    .accessibilityIdentifier("machine.load.chart")
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: display.move(1)
                        case .decrement: display.move(-1)
                        @unknown default: break
                        }
                    }
                if window.peakProcessor != nil || window.highMemory != nil {
                    ViewThatFits(in: .horizontal) {
                        HStack { readings(window) }.fixedSize()
                        VStack(alignment: .leading) { readings(window) }
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(detail.indices, id: \.self) { i in Text(verbatim: detail[i]) }
                }
                .font(.footnote).monospacedDigit()
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("machine.load.detail")
                if let summary = Display.summary(window) {
                    Text(verbatim: summary)
                        .font(.footnote).monospacedDigit()
                        .accessibilityIdentifier("machine.load.summary")
                }
                let cadence = Duration.seconds(Limits.hotSampleEvery).formatted(.units(width: .wide))
                let interval = Duration.seconds(Int64(display.period.bucketSeconds)).formatted(.units(width: .wide))
                Text(verbatim: "Read at \(Display.time(series.measuredMs)) by the host clock. Times shown in your time zone. Sampled every \(cadence) during this engine run. Each point covers \(interval). Processor usage is estimated from processes present in consecutive readings. Gaps mean no measurement.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
        .transaction { if reduceMotion { $0.disablesAnimations = true } }
        .onChange(of: series.reportID) { display = Display(series) }
    }

    private func readings(_ window: MachineLoadSeries.Window) -> some View {
        ForEach(Display.Reading.allCases, id: \.self) { choice in
            if let sample = choice.sample(in: window) {
                Button(choice.title) {
                    guard display.series.reportID == series.reportID, display.window == window else { return }
                    display.inspect(choice)
                }
                .font(.footnote.weight(display.reading == choice ? .semibold : .regular))
                .buttonStyle(.bordered)
                .accessibilityLabel(Text(verbatim: "Inspect \(choice.title)"))
                .accessibilityValue(Text(verbatim: Display.observation(choice, sample: sample).joined(separator: ". ")))
                .accessibilityAddTraits(display.reading == choice ? .isSelected : [])
                .accessibilityIdentifier("machine.load.\(choice.rawValue)")
            }
        }
    }

    private var periods: some View {
        ForEach(MachineLoadSeries.Period.allCases, id: \.self) { period in
            Button(period.rawValue) { display.show(period) }
                .font(.subheadline.weight(display.period == period ? .semibold : .regular))
                .buttonStyle(.bordered)
                .overlay {
                    if display.period == period {
                        RoundedRectangle(cornerRadius: 6).strokeBorder(processor, lineWidth: 1.5)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .accessibilityAddTraits(display.period == period ? .isSelected : [])
                .accessibilityIdentifier("machine.load.\(period.rawValue.lowercased())")
        }
    }

    private func legend(_ bucket: MachineLoadSeries.Bucket) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Circle().fill(processor).frame(width: 8, height: 8).accessibilityHidden(true)
                Text(verbatim: "Processor \(Display.measure(bucket.processor, count: bucket.processorCount))")
            }
            HStack {
                Rectangle().stroke(memory, lineWidth: 2).frame(width: 8, height: 8).accessibilityHidden(true)
                Text(verbatim: "Memory \(Display.measure(bucket.memory, count: bucket.memoryCount))")
            }
        }
        .font(.subheadline).monospacedDigit()
    }

    private func graph(_ buckets: [MachineLoadSeries.Bucket], index: Int) -> some View {
        HStack(spacing: 4) {
            VStack(alignment: .trailing) {
                Text("100%")
                Spacer()
                Text("50%")
                Spacer()
                Text("0%")
            }
            .font(.caption2).foregroundStyle(.secondary)
            GeometryReader { proxy in
                Canvas { context, size in
                    // Leave room for complete marks at both ends of the scale.
                    let step = size.width / CGFloat(buckets.count)
                    let side = min(8, step * 0.7)
                    let diameter = min(5, step * 0.5)
                    let inset = side / 2 + 1
                    for y in [inset, size.height / 2, size.height - inset] {
                        var rule = Path()
                        rule.move(to: CGPoint(x: 0, y: y))
                        rule.addLine(to: CGPoint(x: size.width, y: y))
                        context.stroke(rule, with: .color(.secondary.opacity(0.35)), lineWidth: 1)
                    }
                    let x = step * (CGFloat(index) + 0.5)
                    var cursor = Path()
                    cursor.move(to: CGPoint(x: x, y: 0))
                    cursor.addLine(to: CGPoint(x: x, y: size.height))
                    context.stroke(cursor, with: .color(.secondary), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    for cpu in [true, false] {
                        let color = cpu ? processor : memory
                        let runs = Display.runs(buckets, cpu ? \.processor : \.memory)
                        for run in runs {
                            let points = run.map { CGPoint(x: $0.x * size.width, y: inset + $0.y * (size.height - 2 * inset)) }
                            var line = Path()
                            line.addLines(points)
                            context.stroke(line, with: .color(color), lineWidth: 1.5)
                            for point in points {
                                if cpu {
                                    let dot = CGRect(x: point.x - diameter / 2, y: point.y - diameter / 2,
                                                     width: diameter, height: diameter)
                                    context.fill(Path(ellipseIn: dot), with: .color(color))
                                } else {
                                    let mark = CGRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side)
                                    context.stroke(Path(mark), with: .color(color), lineWidth: min(1.5, side / 3))
                                }
                            }
                        }
                    }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let point): display.inspect(point.x, width: proxy.size.width)
                    case .ended: display.inspect(nil, width: proxy.size.width)
                    }
                }
                .onTapGesture { point in display.inspect(point.x, width: proxy.size.width) }
                .simultaneousGesture(DragGesture().onChanged { drag in
                    if abs(drag.translation.width) > abs(drag.translation.height) {
                        display.inspect(drag.location.x, width: proxy.size.width)
                    }
                })
            }
            .padding(.horizontal, 6)
        }
        .frame(height: 140)
        .focusable()
        .onKeyPress(.leftArrow) { display.move(-1); return .handled }
        .onKeyPress(.rightArrow) { display.move(1); return .handled }
    }
}
