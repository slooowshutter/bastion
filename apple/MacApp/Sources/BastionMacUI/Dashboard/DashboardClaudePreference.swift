import BastionKit
import SwiftUI

struct DashboardClaudePreference: View {
    @ObservedObject var usage: DashboardUsage
    let target: UsageChange<ClaudePreference>.Target
    let look: DashboardLook
    let allowance: UsageAllowance?

    var body: some View {
        let policy = target.policy
        let name = policy.account.name
        let label = "\(name) in \(policy.owner.name) on \(target.machine)"
        let id = "\(DashboardUsageID.account(name)).priority"
        let selection = usage.chosen == target
        let change = usage.orderChange
        VStack(alignment: .leading, spacing: 8) {
            if policy.first {
                Label("First in account order", systemImage: "checkmark")
                    .foregroundStyle(look.strong)
                    .accessibilityLabel("First in Claude account order, \(label)")
                    .accessibilityIdentifier("\(id).first")
                if change.confirmed == target, usage.preference(for: name) == target {
                    let text = policy.success(on: target.machine)
                    Text(verbatim: text)
                        .foregroundStyle(look.body)
                        .accessibilityIdentifier("\(id).confirmed")
                        .onAppear { AccessibilityNotification.Announcement(text).post() }
                }
                if let visit = usage.modeVisit(for: name) {
                    DashboardClaudeMode(usage: usage, visit: visit, look: look)
                }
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
                Button { Task { await usage.choose(target) } } label: {
                    DashboardClaudeChoiceLabel(action: policy.action, allowance: allowance, look: look)
                }
                    .buttonStyle(.plain)
                    .disabled(change.busy || change.prepared || usage.modeEditor.busy)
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

struct DashboardClaudeChoiceLabel: View {
    let action: String
    let allowance: UsageAllowance?
    let look: DashboardLook

    var emphasized: Bool {
        switch allowance {
        case .low, .reached: true
        case .remaining, nil: false
        }
    }

    var body: some View {
        Text(verbatim: action)
            .foregroundStyle(emphasized ? look.onStatus : look.accent)
            .padding(.horizontal, emphasized ? DashboardMetrics.pageItemPadding : 0)
            .frame(minHeight: emphasized ? DashboardMetrics.filterHeight : nil)
            .background(emphasized ? look.strong : Color.clear, in: RoundedRectangle(cornerRadius: look.innerRadius))
    }
}
