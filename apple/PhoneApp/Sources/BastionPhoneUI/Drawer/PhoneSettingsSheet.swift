import SwiftUI

// Settings, from the account at the foot of the drawer (d1-claude.tsx `SettingsSheet`): the account, then the
// settings the app had in other places (Voice from Ideas, Machines and Network from the workspaces' pill) and the
// iPhone's notifications. Each opens its own sheet over this one.

private typealias C = PhoneTheme.Color

struct PhoneSettingsSheet<Voice: View>: View {
    var accountName: String
    var accountDetail: String
    var usage: Double?
    var machines: [PhoneMachineRow]
    var actions: WorkspacesActions
    var usageSource: @MainActor (String) -> PhoneUsageSource?
    @ViewBuilder var voice: () -> Voice

    @Environment(\.dismiss) private var dismiss
    @State private var showing: Shown?

    private enum Shown: String, Identifiable {
        case usage, voice, machines, network
        var id: String { rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Settings")
                    .phoneFont(20, .semibold)
                    .foregroundStyle(C.text)
                Spacer()
                Button("Done") { dismiss() }
                    .phoneFont(16, .semibold)
                    .foregroundStyle(C.accent)
                    .accessibilityIdentifier("settings.done")
            }
            .padding(.top, 24)
            .padding(.bottom, 20)
            HStack(spacing: 12) {
                Text(String(accountName.first.map(String.init) ?? "B").uppercased())
                    .phoneFont(20, .semibold)
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(C.accent))
                VStack(alignment: .leading, spacing: 2) {
                    Text(accountName.isEmpty ? "Bastion" : accountName).phoneFont(17, .semibold).foregroundStyle(C.text)
                    if !accountDetail.isEmpty { Text(accountDetail).phoneFont(13.5).foregroundStyle(C.soft) }
                }
                Spacer(minLength: 0)
                if let usage { PhoneUsageRing(used: usage) }
            }
            .padding(.bottom, 24)
            VStack(spacing: 0) {
                row("Usage", symbol: "chart.bar", id: "usage") { showing = .usage }
                row("Voice", symbol: "waveform", id: "voice") { showing = .voice }
                row("Machines", symbol: "desktopcomputer", id: "machines", detail: machines.count == 1 ? "1 Mac" : "\(machines.count) Macs") {
                    showing = .machines
                }
                if actions.network != nil {
                    row("Network", symbol: "wifi", id: "network") { showing = .network }
                }
                row("Notifications", symbol: "bell", id: "notifications", last: true, outside: true) { PhoneRoot.openSettings() }
            }
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(C.surface))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(C.line))
            Text("Light or dark follows the iPhone's setting.")
                .phoneFont(13)
                .foregroundStyle(C.faint)
                .padding(.top, 12)
                .padding(.horizontal, 4)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, PhoneTheme.Metric.side + 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(C.bg.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationCornerRadius(24)
        .presentationBackground(C.bg)
        .sheet(item: $showing) { shown in
            switch shown {
            case .usage: PhoneUsageSheet(machines: machines, source: usageSource)
            case .voice: voice()
            case .machines: MachinesSheet(machines: machines, actions: actions)
            case .network:
                if let network = actions.network { NetworkSheet(machines: machines, network: network) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet.settings")
    }

    private func row(
        _ title: String, symbol: String, id: String, detail: String? = nil, last: Bool = false, outside: Bool = false,
        action: @escaping @MainActor () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).phoneFont(16).foregroundStyle(C.soft).frame(width: 24)
                Text(title).phoneFont(16).foregroundStyle(C.text)
                Spacer(minLength: 0)
                if let detail { Text(detail).phoneFont(14.5).foregroundStyle(C.soft) }
                Image(systemName: outside ? "arrow.up.right" : "chevron.right").phoneFont(12.5, .semibold).foregroundStyle(C.faint)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .overlay(alignment: .bottom) {
            if !last { Rectangle().fill(C.line).frame(height: 1).padding(.leading, 50) }
        }
        .accessibilityIdentifier("settings.\(id)")
    }
}
