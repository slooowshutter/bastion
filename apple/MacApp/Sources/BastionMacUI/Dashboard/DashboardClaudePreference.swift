import BastionKit
import SwiftUI

struct DashboardClaudePreference: View {
    @ObservedObject var usage: DashboardUsage
    let target: UsageChange<ClaudePreference>.Target
    let look: DashboardLook

    var body: some View {
        let policy = target.policy
        let name = policy.account.name
        let label = "\(name) in \(policy.owner.name) on \(target.machine)"
        let id = "\(DashboardUsageID.account(name)).priority"
        let selection = usage.chosen == target
        let change = usage.orderChange
        VStack(alignment: .leading, spacing: 8) {
            if policy.first {
                Label("First choice for new chats", systemImage: "checkmark")
                    .foregroundStyle(look.strong)
                    .accessibilityLabel("First choice for new Claude chats, \(label)")
                    .accessibilityIdentifier("\(id).first")
            } else if selection && change.prepared {
                Text(verbatim: policy.confirmation(on: target.machine))
                    .foregroundStyle(look.body)
                HStack {
                    Button("Cancel") {
                        if usage.chosen == target && !change.busy { usage.clearPreference() }
                    }
                    .accessibilityIdentifier("\(id).cancel")
                    Button("Confirm") { Task { await usage.confirm(target) } }
                        .accessibilityLabel("Confirm first choice, \(label)")
                        .accessibilityIdentifier("\(id).confirm")
                }
                .controlSize(.small)
            } else {
                Button(policy.action) { Task { await usage.choose(target) } }
                    .buttonStyle(.plain)
                    .foregroundStyle(look.accent)
                    .disabled(change.busy || change.prepared)
                    .accessibilityLabel("Use \(label) for new Claude chats")
                    .accessibilityIdentifier("\(id).choose")
                if selection, let message = change.message {
                    Text(verbatim: message).foregroundStyle(look.strong)
                }
            }
        }
        .font(look.ui(DashboardMetrics.bodyFont))
        .fixedSize(horizontal: false, vertical: true)
    }
}
