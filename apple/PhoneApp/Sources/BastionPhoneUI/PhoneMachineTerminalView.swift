import SwiftUI

struct PhoneMachineTerminalButton: View {
    let mac: PhoneMachineRow
    let model: PhoneModel
    let health: PhoneMachineHealth
    let open: @MainActor (PhoneMachineRow, PhoneMachineHealth.LoadTarget) -> Void

    var body: some View {
        let target = PhoneMachineTerminal.target(mac, in: model, health: health)
        VStack(alignment: .leading, spacing: 4) {
            Button {
                if let target { open(mac, target) }
            } label: {
                Label("Open a terminal", systemImage: "terminal")
                    .frame(minHeight: PhoneTheme.Metric.tap)
            }
            .buttonStyle(PhonePlainStyle())
            .foregroundStyle(target == nil ? PhoneTheme.Color.mute : PhoneTheme.Color.accent)
            .disabled(target == nil)
            .accessibilityLabel(Text(verbatim: "Open a terminal on \(mac.machine.name)"))
            .accessibilityIdentifier("machines.terminal.\(mac.recordID)")
            Text(verbatim: target != nil
                 ? "Starts in the home folder. Leaving this screen keeps the terminal open on the Mac."
                 : model.terminal != nil ? "Leave your current terminal first." : "Requires a connected Mac with terminal support and current health information.")
                .font(.footnote).foregroundStyle(PhoneTheme.Color.soft)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, PhoneTheme.Metric.side)
        .padding(.bottom, PhoneTheme.Metric.side)
    }
}

struct PhoneMachineTerminalScreen: View {
    let session: PhoneMachineTerminal
    let back: @MainActor @Sendable () -> Void

    var body: some View {
        Group {
            if let live = session.screen(back: back) {
                TerminalScreen(values: live.values, actions: live.actions)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text(verbatim: "Terminal on \(session.mac.machine.name)").font(.headline)
                    Text(verbatim: session.problem ?? session.status)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("machines.terminal.status")
                    if session.problem == nil {
                        Button("Stop waiting") { session.end() }
                            .frame(minHeight: PhoneTheme.Metric.tap)
                            .accessibilityIdentifier("machines.terminal.stop")
                    } else {
                        Button("Back to Machines", action: back)
                            .frame(minHeight: PhoneTheme.Metric.tap)
                            .accessibilityIdentifier("machines.terminal.back")
                    }
                }
                .padding(PhoneTheme.Metric.side)
            }
        }
        .onChange(of: session.current) { if !session.current { session.end() } }
    }
}
