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
                Text(verbatim: "On \(machine), chats can resume when the limit resets. A chat can override the default. The longest wait still applies. Turning this on won’t schedule a restart for chats already waiting without one.")
            }
            ForEach(usage.resetDefaults, id: \.policy.id) { target in
                Rectangle().fill(look.line).frame(height: 0.5)
                DashboardResetWindow(usage: usage, target: target, look: look)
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
