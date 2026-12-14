import BastionKit
import SwiftUI

typealias PhoneMachineReading = MachineMeterReading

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
