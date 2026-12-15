import BastionKit
import SwiftUI

struct DashboardResetDefault: View {
    @ObservedObject var usage: DashboardUsage
    let look: DashboardLook

    var body: some View {
        VStack(alignment: .leading, spacing: DashboardMetrics.gap) {
            Text("Automatically restart after a limit")
                .font(look.ui(DashboardMetrics.blockTitleFont, .medium))
                .foregroundStyle(look.strong)
            if let machine = usage.resetDefaults.first?.machine {
                Text(verbatim: "On \(machine), chats can resume when the limit resets. Each chat’s own choice wins. Turning this on won’t schedule a restart for chats already waiting without one.")
            }
            ForEach(usage.resetDefaults, id: \.policy.id) { target in
                let policy = target.policy
                Rectangle().fill(look.line).frame(height: 0.5)
                DashboardUsageSwitch(
                    target: target, look: look, title: policy.owner.name,
                    switchLabel: "Automatically restart after a limit for \(policy.owner.name) on \(target.machine)",
                    identifier: "usage-reset-default-\(policy.id)", enabled: true,
                    resolve: { usage.currentResetDefault(policy.id) }
                ) { EmptyView() }
            }
        }
        .font(look.ui(DashboardMetrics.bodyFont))
        .foregroundStyle(look.soft)
        .fixedSize(horizontal: false, vertical: true)
        .padding(DashboardUsageMetrics.pad)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashboardCard(look)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("usage-reset-defaults")
    }
}
