import Foundation

/// A host-clock snapshot. An empty bucket is a gap, never evidence of sleep.
public struct MachineLoadSeries: Sendable, Equatable {
    public enum Period: String, CaseIterable, Sendable {
        case hour = "Hour", day = "Day", week = "Week", month = "Month"

        var seconds: UInt64 {
            switch self {
            case .hour: 3_600
            case .day: 24 * Period.hour.seconds
            case .week: 7 * Period.day.seconds
            case .month: UInt64(Limits.machineLoadHistory)
            }
        }

        var bucketSeconds: UInt64 {
            switch self {
            case .hour: UInt64(Limits.hotSampleEvery)
            case .day: Period.hour.seconds
            case .week: 3 * Period.hour.seconds
            case .month: Period.day.seconds
            }
        }
    }

    public struct Bucket: Equatable, Sendable, Identifiable {
        public var id: UInt64 { startMs }
        public let startMs: UInt64
        public let endMs: UInt64
        public let processor: Int?
        public let memory: Int?
        public let last: BNMachineLoadSample?
        public let count: Int
        public let processorCount: Int
        public let memoryCount: Int

        fileprivate init(start: UInt64, end: UInt64, samples: ArraySlice<BNMachineLoadSample>) {
            startMs = start
            endMs = end
            count = samples.count
            last = samples.last
            let processors = samples.compactMap { $0.hasProcessorPercent ? $0.processorPercent : nil }
            let memories = samples.compactMap { $0.hasMemoryPercent ? $0.memoryPercent : nil }
            processorCount = processors.count
            memoryCount = memories.count
            processor = Self.average(processors)
            memory = Self.average(memories)
        }

        private static func average(_ values: [UInt32]) -> Int? {
            guard !values.isEmpty else { return nil }
            let sum = values.reduce(0) { $0 + Int($1) }
            return (sum + values.count / 2) / values.count
        }
    }

    public struct Window: Equatable, Sendable {
        public let total: Bucket
        public let buckets: [Bucket]
        public let hasEarlier: Bool
        let peakProcessor: BNMachineLoadSample?
        let firstMemory: BNMachineLoadSample?
        let lastMemory: BNMachineLoadSample?
        let highMemory: BNMachineLoadSample?
        let lowMemory: BNMachineLoadSample?
    }

    // Two hosts can return identical readings. Chart selection belongs to one report.
    let reportID = UUID()
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.measuredMs == rhs.measuredMs && lhs.samples == rhs.samples
    }

    public let measuredMs: UInt64
    private let samples: [BNMachineLoadSample]

    public init?(_ value: BNMachineLoad) {
        let span = Period.month.seconds * 1_000
        let tick = Period.hour.bucketSeconds * 1_000
        let now = value.measuredMs
        guard value.unknownFields.data.isEmpty, now > 0, now <= UInt64(Date.distantFuture.timeIntervalSince1970 * 1_000),
              value.samples.count <= span / tick else { return nil }
        var previous: UInt64?
        for sample in value.samples {
            guard sample.unknownFields.data.isEmpty, sample.atMs > 0, sample.atMs <= now, now - sample.atMs < span,
                  sample.processes > 0, sample.processorPercent <= 100, sample.memoryPercent <= 100 else { return nil }
            if let previous {
                guard sample.atMs >= previous + tick else { return nil }
            }
            previous = sample.atMs
        }
        measuredMs = now
        samples = value.samples
    }

    /// The right endpoint is included. Each reading belongs to just one period, even at a boundary.
    public func window(_ period: Period, earlier: Int = 0) -> Window? {
        let span = period.seconds * 1_000
        let tick = period.bucketSeconds * 1_000
        guard earlier >= 0, earlier < Period.month.seconds / period.seconds else { return nil }
        let offset = UInt64(earlier) * span
        guard measuredMs > offset else { return nil }
        let end = measuredMs - offset
        if earlier > 0, samples.first.map({ $0.atMs > end }) ?? true { return nil }
        let start = end >= span ? end - span : 0
        let reading = samples.drop(while: { $0.atMs <= start }).prefix(while: { $0.atMs <= end })
        let total = Bucket(start: start, end: end, samples: reading)
        // A bucket average can hide a spike. Keep the first occurrence of a tied peak.
        var peak: BNMachineLoadSample?
        var firstMemory: BNMachineLoadSample?
        var lastMemory: BNMachineLoadSample?
        var highMemory: BNMachineLoadSample?
        var lowMemory: BNMachineLoadSample?
        for sample in reading {
            if sample.hasMemoryPercent {
                if firstMemory == nil { firstMemory = sample }
                lastMemory = sample
                if highMemory.map({ sample.memoryPercent > $0.memoryPercent }) ?? true { highMemory = sample }
                if lowMemory.map({ sample.memoryPercent < $0.memoryPercent }) ?? true { lowMemory = sample }
            }
            guard sample.hasProcessorPercent else { continue }
            if let peak, peak.processorPercent >= sample.processorPercent { continue }
            peak = sample
        }
        var buckets: [Bucket] = []
        var remaining = reading
        var left = start
        while left < end {
            let right = min(left + tick, end)
            let points = remaining.prefix(while: { $0.atMs <= right })
            buckets.append(Bucket(start: left, end: right, samples: points))
            remaining = remaining.dropFirst(points.count)
            left = right
        }
        let older = samples.first.map { $0.atMs <= start } ?? false
        return Window(total: total, buckets: buckets, hasEarlier: older && earlier + 1 < Period.month.seconds / period.seconds,
                      peakProcessor: peak, firstMemory: firstMemory, lastMemory: lastMemory,
                      highMemory: highMemory, lowMemory: lowMemory)
    }
}
