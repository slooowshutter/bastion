import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home
private typealias M = PhoneTheme.Metric

struct PhoneUsageWaitList: View {
    let now: Date
    let current: @MainActor () -> [UsageWaitAction.Target]?

    var body: some View {
        if let targets = current() {
            VStack(alignment: .leading, spacing: H.gap) {
                Text(verbatim: UsageWait.summary(targets.map(\.policy)))
                    .phoneFont(H.rowSize, .semibold).foregroundStyle(targets.isEmpty ? C.soft : C.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("usage.wait.summary")
                ForEach(targets, id: \.policy.id) { target in
                    row(target)
                }
            }
        } else {
            Text("Waiting chats are unavailable on this Mac.")
                .phoneFont(H.rowSize).foregroundStyle(C.soft)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("usage.wait.unavailable")
        }
    }

    private func row(_ target: UsageWaitAction.Target) -> some View {
        let wait = target.policy
        return VStack(alignment: .leading, spacing: H.gap) {
            Text(verbatim: wait.title)
                .phoneFont(H.rowSize, .semibold).foregroundStyle(C.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("usage.wait.title")
            Text(verbatim: [wait.workspace, wait.agent, wait.account].filter { !$0.isEmpty }.joined(separator: " · "))
                .phoneFont(H.detailSize, .medium).foregroundStyle(C.body)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: wait.detail(now: now, timeZone: .current, locale: .current))
                .phoneFont(H.detailSize).foregroundStyle(C.soft)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("usage.wait.detail")
            PhoneUsageToggle<UsageWait>(
                target: target, current: { current()?.first { $0.policy.id == wait.id && $0.policy.canChange } },
                scope: "usage.wait", label: "Restart automatically",
                spoken: "Restart \(wait.title) automatically in \(wait.workspace) on \(target.machine)",
                question: "Change restart for this chat?")
                .disabled(!wait.canChange)
        }
        .padding(M.cardInside)
        .background(C.surface, in: RoundedRectangle(cornerRadius: M.cardRadius))
    }
}
