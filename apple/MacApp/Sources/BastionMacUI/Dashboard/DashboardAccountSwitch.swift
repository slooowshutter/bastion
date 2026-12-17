import BastionKit
import SwiftUI

struct DashboardAccountSwitch: View {
    @ObservedObject var usage: DashboardUsage
    let look: DashboardLook

    var body: some View {
        VStack(alignment: .leading, spacing: DashboardMetrics.gap) {
            Text("Switch accounts at the limit")
                .font(look.ui(DashboardMetrics.blockTitleFont, .medium))
                .foregroundStyle(look.strong)
            if let machine = usage.switching.first?.machine {
                Text(verbatim: "On \(machine), automatic switching lets a chat try the next available account of the same kind. With switching off, the chat waits for you or a scheduled reset.")
            }
            ForEach(usage.switching, id: \.policy.id) { target in
                Rectangle().fill(look.line).frame(height: 0.5)
                DashboardUsageSwitch(
                    target: target, look: look, title: target.policy.owner.name,
                    switchLabel: "Switch accounts at the limit for \(target.policy.owner.name) on \(target.machine)",
                    identifier: "usage-order-switch-\(target.policy.id)", enabled: true,
                    resolve: { usage.currentSwitches().first { $0 == target } }
                ) {
                    ForEach(target.policy.orders, id: \.self) { order in
                        Text(verbatim: order)
                            .foregroundStyle(target.policy.automatic ? look.strong : look.soft)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(target.policy.automatic ? look.tint : look.wash, in: RoundedRectangle(cornerRadius: 6))
                    }
                }
            }
        }
        .font(look.ui(DashboardMetrics.bodyFont))
        .foregroundStyle(look.soft)
        .fixedSize(horizontal: false, vertical: true)
        .padding(DashboardUsageMetrics.pad)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashboardCard(look)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("usage-order")
    }
}

struct DashboardUsageSwitch<Policy: UsageLimitPolicy, Detail: View>: View {
    let target: UsageChange<Policy>.Target
    let look: DashboardLook
    let title: String
    let switchLabel: String
    let identifier: String
    let enabled: Bool
    let resolve: @MainActor () -> UsageChange<Policy>.Target?
    var notice: (@MainActor () -> String?)? = nil
    var restartHeld = false
    @State var action = UsageChange<Policy>()
    @ViewBuilder var detail: () -> Detail
    @State private var asking = false
    @State private var visible = false

    private var policy: Policy { target.policy }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(verbatim: title)
                    .font(look.ui(DashboardMetrics.bodyFont, .medium))
                    .foregroundStyle(look.strong)
                Spacer(minLength: 0)
                Text(restartHeld ? "Off" : policy.automatic ? "Automatic" : "Manual")
                    .font(look.ui(DashboardMetrics.smallFont))
                    .accessibilityHidden(true)
                Toggle(isOn: Binding(get: { !restartHeld && policy.automatic }, set: { change($0) })) {
                    Text(verbatim: switchLabel)
                }
                .toggleStyle(.switch)
                .labelsHidden()
                .accessibilityLabel(Text(verbatim: switchLabel))
                .disabled(!enabled || action.busy || action.prepared)
                .accessibilityIdentifier(identifier)
            }
            detail()
            if let message = action.message {
                Text(verbatim: message).foregroundStyle(look.strong)
            }
            if action.confirmed == target, current() == target, let text = notice?() {
                Text(verbatim: text)
                    .foregroundStyle(look.strong)
                    .accessibilityIdentifier(identifier + ".confirmed")
                    .onAppear { AccessibilityNotification.Announcement(text).post() }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
        .onAppear { visible = true }
        .onDisappear {
            visible = false
            asking = false
            action.updated(nil)
        }
        .onChange(of: target) {
            action.updated(current())
            asking = false
        }
        .alert("\(policy.action)?", isPresented: $asking) {
            Button("Cancel", role: .cancel) { action.cancel() }
            Button(policy.action) {
                Task { await action.confirm(current: { current() }) }
            }
        } message: {
            Text(verbatim: policy.confirmation(on: target.machine))
        }
    }

    private func current() -> UsageChange<Policy>.Target? {
        guard visible, enabled else { return nil }
        return resolve()
    }

    private func change(_ value: Bool) {
        guard value != policy.automatic else { return }
        Task {
            if await action.prepare(target, current: { current() }) { asking = true }
        }
    }
}
