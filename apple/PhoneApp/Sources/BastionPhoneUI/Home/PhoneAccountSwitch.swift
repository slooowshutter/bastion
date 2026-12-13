import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home
private typealias M = PhoneTheme.Metric

struct PhoneAccountSwitch: View {
    let target: AccountSwitchAction.Target
    let current: @MainActor () -> AccountSwitchAction.Target?
    @State private var action = AccountSwitchAction()
    @State private var confirming = false
    @State private var task: Task<Void, Never>?

    /// Reuse the Usage report's check of pairing, connection, generation
    /// and epoch. Resolve the organization from the current host stream.
    static func target(_ id: String, on model: PhoneModel, verified: PhoneModelSpendSource) -> AccountSwitchAction.Target? {
        let identity = verified.id.machine
        guard verified.current(), let host = model.hosts.first(where: { $0.id == identity.recordID }),
              let machine = OrganizationAccounts.display(host.record.name),
              model.hosts.count(where: { OrganizationAccounts.display($0.record.name)?.lowercased() == machine.lowercased() }) == 1,
              let connection = model.connection(ofRecord: identity.recordID), ObjectIdentifier(connection) == identity.connection,
              let owner = host.work.organizations.first(where: { $0.organizationID == id }),
              let policy = AccountSwitch(owner, in: host.work.organizations) else { return nil }
        return .init(hostID: identity.hostID, machine: machine, connection: connection, policy: policy)
    }

    var body: some View {
        let policy = target.policy
        VStack(alignment: .leading, spacing: H.gap) {
            Toggle(isOn: Binding(get: { policy.automatic }, set: { change($0) })) {
                Text(verbatim: policy.owner.name)
                    .phoneFont(H.rowSize, .semibold).foregroundStyle(C.text)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .toggleStyle(.switch)
            .tint(C.accent)
            .frame(minHeight: M.tap)
            .disabled(task != nil || action.busy || action.prepared)
            .accessibilityLabel(Text(verbatim: "Switch accounts at the limit for \(policy.owner.name) on \(target.machine)"))
            .accessibilityIdentifier("usage.switch.toggle")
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
            if let message = action.message {
                Text(verbatim: message)
                    .phoneFont(H.detailSize).foregroundStyle(C.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("usage.switch.message")
            }
        }
        .padding(M.cardInside)
        .background(C.surface, in: RoundedRectangle(cornerRadius: M.cardRadius))
        .alert("Switch accounts at the limit?", isPresented: $confirming) {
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
            task?.cancel()
            confirming = false
            action.updated(current())
        }
        .onDisappear {
            task?.cancel()
            confirming = false
            action.updated(nil)
        }
    }

    private func change(_ automatic: Bool) {
        guard task == nil, !action.busy, !action.prepared, automatic != target.policy.automatic else { return }
        task = Task {
            defer { task = nil }
            if await action.prepare(target, current: { current() }), !Task.isCancelled {
                confirming = true
            }
        }
    }
}
