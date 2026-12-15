import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color

struct PhoneMachineFacts: View {
    let facts: MachineFacts

    var body: some View {
        VStack(alignment: .leading, spacing: PhoneTheme.Home.gap) {
            Text(verbatim: facts.hardware ?? "Hardware unknown")
                .accessibilityIdentifier("machines.facts.hardware")
            Text(verbatim: facts.system ?? "macOS version unknown")
                .accessibilityIdentifier("machines.facts.system")
            if let engine = facts.engine {
                Text(verbatim: "Engine \(engine)")
                    .accessibilityIdentifier("machines.facts.engine")
            }
            let power = facts.power ?? "Power source unknown"
            Label(power, systemImage: powerIcon)
                .foregroundStyle(facts.onBattery == true ? C.orange : C.text)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: power))
                .accessibilityIdentifier("machines.facts.power")
            Text("Measured \(facts.measured.formatted(date: .abbreviated, time: .standard))")
                .foregroundStyle(C.soft)
                .accessibilityIdentifier("machines.facts.measured")
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var powerIcon: String {
        guard let battery = facts.onBattery else { return "questionmark.circle" }
        return battery ? "batteryblock" : "powerplug"
    }
}
