import BastionKit
import SwiftUI

/// One observation on the Mac's clock. A later reading with a missing metric
/// cannot borrow that metric from an earlier sample.
struct PhoneMachineReading: Equatable {
    let at: Date
    let processor: UInt32?
    let memory: UInt32?

    init?(_ health: BNMachineHealth) {
        guard health.os == "macos", health.hasMemoryFreePercent, health.memoryFreePercent <= 100,
              health.nowMs > 0 else { return nil }
        at = Date(timeIntervalSince1970: Double(health.nowMs) / 1_000)
        guard at < .distantFuture else { return nil }
        processor = nil
        memory = 100 - health.memoryFreePercent
    }

    init?(_ series: MachineLoadSeries) {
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

    func schedule(from now: Date, offset: TimeInterval) -> [Date] {
        let start = at.addingTimeInterval(-offset)
        let end = start.addingTimeInterval(Limits.hotSampleEvery)
        guard now < end, start < now.addingTimeInterval(Limits.hotSampleEvery) else { return [] }
        // The welcome clock can lag a new response. Schedule its actual
        // instant rather than waiting for another model update to redraw.
        return start > now ? [now, start, end] : [now, end]
    }
}

struct PhoneMachineMeters: View {
    let mac: PhoneMachineRow
    let store: PhoneMachineHealth

    var body: some View {
        let now = store.clock()
        if let sample = store.meter(mac, at: now) {
            TimelineView(.explicit(sample.dates)) { time in
                if time.date >= sample.localDate, let end = sample.dates.last, time.date < end {
                    PhoneMachineBars(machine: mac.machine.name, reading: sample.reading, localDate: sample.localDate)
                        .accessibilityIdentifier("machines.meters.\(mac.id)")
                }
            }
        }
    }
}

struct PhoneMachineBars: View {
    private typealias H = PhoneTheme.Home
    private typealias C = PhoneTheme.Color
    let machine: String
    let reading: PhoneMachineReading
    let localDate: Date
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap))
            : AnyLayout(HStackLayout(spacing: H.gap))
        let timestamp = reading.at.formatted(date: .omitted, time: .standard)
        VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) {
            layout {
                if let processor = reading.processor { bar("CPU estimate", processor, C.accent) }
                if let memory = reading.memory { bar("RAM in use", memory, C.blue) }
            }
            Text("Sampled \(timestamp) · \(Text(localDate, style: .relative)) ago")
                .foregroundStyle(C.soft)
        }
        .phoneFont(H.detailSize)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: [
            machine, reading.processor.map { "CPU estimate \($0)%" }, reading.memory.map { "RAM in use \($0)%" },
            "Sampled \(timestamp)"
        ].compactMap { $0 }.joined(separator: ", ")))
        .accessibilityValue(Text("\(Text(localDate, style: .relative)) ago"))
    }

    private func bar(_ label: String, _ amount: UInt32, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) {
            Text(verbatim: "\(label) \(amount)%").foregroundStyle(C.body).monospacedDigit()
            ProgressView(value: Double(amount), total: 100).tint(tint)
        }
    }
}
