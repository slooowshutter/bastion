import BastionKit
import SwiftUI

struct DashboardUsageWait: View {
    let usage: DashboardUsage
    let waiting: DashboardUsage.Waiting
    let look: DashboardLook
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: DashboardMetrics.gap) {
            Text("Continue at the reset")
                .font(look.ui(DashboardMetrics.blockTitleFont, .medium))
                .foregroundStyle(look.strong)
            if let rows = waiting.rows, !rows.isEmpty {
                Text(verbatim: "On \(waiting.machine), chats with automatic restart can resume work while you’re away. Oldest activity first.")
                let order = rows.map(\.policy.id)
                ForEach(rows, id: \.policy.id) { target in
                    Rectangle().fill(look.line).frame(height: 0.5)
                    let chat = target.policy
                    DashboardUsageSwitch(
                        target: target, look: look, title: chat.title,
                        switchLabel: "Automatically restart \(chat.title) in \(chat.workspace) on \(target.machine) after a limit",
                        identifier: "usage-wait-switch-\(chat.id)", enabled: chat.canChange,
                        resolve: { usage.wait(id: chat.id, order: order) },
                        notice: { chat.restartNotice(now: usage.usage()?.now() ?? usage.data.now,
                                                     timeZone: usage.data.timeZone, locale: locale) }
                    ) {
                        Text(verbatim: [chat.workspace, chat.agent, chat.account].filter { !$0.isEmpty }.joined(separator: " · "))
                        Text(verbatim: chat.detail(now: usage.data.now, timeZone: usage.data.timeZone, locale: locale))
                            .monospacedDigit()
                            .foregroundStyle(look.body)
                    }
                }
                .id(order)
            } else {
                Text(verbatim: waiting.summary)
            }
        }
        .font(look.ui(DashboardMetrics.bodyFont))
        .foregroundStyle(look.soft)
        .fixedSize(horizontal: false, vertical: true)
        .padding(DashboardUsageMetrics.pad)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashboardCard(look)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("usage-waiting")
    }
}
