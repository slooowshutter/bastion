import Foundation

/// One observation on the Mac's clock. A later reading with a missing metric
/// cannot borrow that metric from an earlier sample.
public struct MachineMeterReading: Equatable, Sendable {
    public let at: Date
    public let processor: UInt32?
    public let memory: UInt32?

    public init?(_ health: BNMachineHealth) {
        guard health.os == "macos", health.hasMemoryFreePercent, health.memoryFreePercent <= 100,
              health.nowMs > 0 else { return nil }
        at = Date(timeIntervalSince1970: Double(health.nowMs) / 1_000)
        guard at < .distantFuture else { return nil }
        processor = nil
        memory = 100 - health.memoryFreePercent
    }

    public init?(_ series: MachineLoadSeries) {
        let tick = UInt64(Limits.hotSampleEvery * 1_000)
        guard let hour = series.window(.hour), let last = hour.total.last,
              series.measuredMs - last.atMs < tick else { return nil }
        at = Date(timeIntervalSince1970: Double(last.atMs) / 1_000)
        memory = last.hasMemoryPercent ? last.memoryPercent : nil
        // At most one observation fits in each hour-view bucket. The first
        // observation or a gap of another full interval has no CPU baseline.
        if last.hasProcessorPercent,
           let prior = hour.buckets.last(where: { bucket in bucket.last.map { $0.atMs < last.atMs } ?? false })?.last,
           last.atMs - prior.atMs < tick + tick {
            processor = last.processorPercent
        } else {
            processor = nil
        }
        guard memory != nil || processor != nil else { return nil }
    }

    public func schedule(from now: Date, offset: TimeInterval) -> [Date] {
        let start = at.addingTimeInterval(-offset)
        let end = start.addingTimeInterval(Limits.hotSampleEvery)
        guard now < end, start < now.addingTimeInterval(Limits.hotSampleEvery) else { return [] }
        // The welcome clock can lag a new response. Schedule its actual
        // instant rather than waiting for another model update to redraw.
        return start > now ? [now, start, end] : [now, end]
    }
}
