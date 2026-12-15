import BastionKit
import SwiftUI

struct DashboardMachineMeters: View {
    let hostID: String
    let name: String
    let look: DashboardLook
    @ObservedObject var load: DashboardMachineLoad

    var body: some View {
        let visit = load.visit
        if let sample = load.meter(for: hostID, at: .now) {
            TimelineView(.explicit(sample.dates)) { time in
                if visit == load.visit, time.date >= sample.localDate,
                   let end = sample.dates.last, time.date < end,
                   load.meter(for: hostID, at: .now) != nil {
                    bars(sample.reading, localDate: sample.localDate)
                }
            }
        }
    }

    private func bars(_ reading: MachineMeterReading, localDate: Date) -> some View {
        let timestamp = reading.at.formatted(date: .omitted, time: .standard)
        let cpu = reading.processor.map { "CPU estimate \($0)%" }
        let ram = reading.memory.map { "RAM in use \($0)%" }
        let origin = "Load history at \(timestamp)"
        return VStack(alignment: .leading, spacing: DashboardMachinesMetrics.factPad) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DashboardMachinesMetrics.cardGap) {
                    bar(cpu, reading.processor, look.accent)
                    bar(ram, reading.memory, look.amber)
                }
                VStack(alignment: .leading, spacing: DashboardMachinesMetrics.factPad) {
                    bar(cpu, reading.processor, look.accent)
                    bar(ram, reading.memory, look.amber)
                }
            }
            Text("\(origin) · \(Text(localDate, style: .relative)) ago")
                .foregroundStyle(look.soft)
        }
        .font(look.ui(DashboardMetrics.smallFont))
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: [name, cpu, ram, origin].compactMap { $0 }.joined(separator: ", ")))
        .accessibilityValue(Text("\(Text(localDate, style: .relative)) ago"))
        .accessibilityIdentifier("dashboard.machines.meters.\(hostID)")
    }

    @ViewBuilder
    private func bar(_ label: String?, _ value: UInt32?, _ color: Color) -> some View {
        if let label, let value {
            VStack(alignment: .leading, spacing: DashboardMachinesMetrics.factPad) {
                Text(verbatim: label).foregroundStyle(look.ink).monospacedDigit()
                ProgressView(value: Double(value), total: 100).progressViewStyle(.linear).tint(color)
            }
        }
    }
}

extension DashboardMachineMeters {
    init(machine: DashboardMachine, look: DashboardLook, load: DashboardMachineLoad) {
        self.init(hostID: machine.id, name: machine.name, look: look, load: load)
    }
}
