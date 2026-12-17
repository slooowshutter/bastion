import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home
private typealias M = PhoneTheme.Metric

struct PhoneAccountSwitch: View {
    let target: AccountSwitchAction.Target
    var activity: (@MainActor (UUID, Bool) -> Void)?
    let current: @MainActor () -> AccountSwitchAction.Target?

    var body: some View {
        let policy = target.policy
        VStack(alignment: .leading, spacing: H.gap) {
            PhoneUsageToggle<AccountSwitch>(
                target: target, current: current, scope: "usage.switch", label: policy.owner.name,
                spoken: "Switch accounts at the limit for \(policy.owner.name) on \(target.machine)",
                question: "Switch accounts at the limit?", activity: activity)
            ForEach(policy.orders, id: \.self) { order in
                Text(verbatim: order)
                    .phoneFont(H.detailSize, .medium)
                    .foregroundStyle(policy.automatic ? C.body : C.soft)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(H.gap)
                    .background(C.sunk, in: RoundedRectangle(cornerRadius: M.cardRadius))
                    .accessibilityLabel(Text(verbatim: policy.owner.name + ", " + order.replacingOccurrences(of: " → ", with: ", then ")))
                    .accessibilityIdentifier("usage.switch.order")
            }
        }
        .padding(M.cardInside)
        .background(C.surface, in: RoundedRectangle(cornerRadius: M.cardRadius))
    }
}

struct PhoneUsageToggle<Policy: UsageLimitPolicy>: View {
    let target: UsageChange<Policy>.Target
    let current: @MainActor () -> UsageChange<Policy>.Target?
    let scope: String
    let label: String
    let spoken: String
    let question: String
    var notice: (@MainActor () -> String?)? = nil
    var held = false
    var activity: (@MainActor (UUID, Bool) -> Void)?

    @State private var action = UsageChange<Policy>()
    @State private var operation = UUID()
    @State private var confirming = false
    @State private var task: Task<Void, Never>?

    var body: some View {
        let policy = target.policy
        VStack(alignment: .leading, spacing: H.gap) {
            Toggle(isOn: Binding(get: { !held && policy.automatic }, set: { change($0) })) {
                Text(verbatim: label)
                    .phoneFont(H.rowSize, .semibold).foregroundStyle(C.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .toggleStyle(.switch)
            .tint(C.accent)
            .frame(minHeight: M.tap)
            .disabled(held || task != nil || action.busy || action.prepared)
            .accessibilityLabel(Text(verbatim: spoken))
            .accessibilityIdentifier(scope + ".toggle")
            if let message = action.message {
                Text(verbatim: message)
                    .phoneFont(H.detailSize).foregroundStyle(C.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(scope + ".message")
            }
            if action.confirmed == target, current() == target, let text = notice?() {
                Text(verbatim: text)
                    .phoneFont(H.detailSize, .semibold).foregroundStyle(C.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(scope + ".confirmed")
                    .onAppear { AccessibilityNotification.Announcement(text).post() }
            }
        }
        .alert(question, isPresented: $confirming) {
            Button(policy.action) {
                guard task == nil, action.prepared else { return }
                task = Task {
                    defer { task = nil }
                    await action.confirm(current: { current() })
                }
            }
            Button("Cancel", role: .cancel) { action.cancel() }
        } message: {
            Text(verbatim: policy.confirmation(on: target.machine))
        }
        .onChange(of: target) {
            confirming = false
            action.updated(current())
            // A confirmed change can reach the host stream before the reply.
            if !action.busy { task?.cancel() }
        }
        .onChange(of: task != nil || action.prepared || action.busy) { _, busy in
            activity?(operation, busy)
        }
        .onDisappear {
            activity?(operation, false)
            task?.cancel()
            confirming = false
            action.updated(nil)
        }
    }

    private func change(_ automatic: Bool) {
        guard !held, task == nil, !action.busy, !action.prepared, automatic != target.policy.automatic else { return }
        task = Task {
            defer { task = nil }
            if await action.prepare(target, current: { current() }), !Task.isCancelled {
                confirming = true
            }
        }
    }
}
