import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home
private typealias M = PhoneTheme.Metric

struct PhoneAgentSetupPlan: View {
    let plan: AgentSetupPlan
    let feedback: String?
    let act: (PhoneToolsComparisonChecks.Action) -> Void

    static func write(_ command: String) -> Bool {
        #if os(iOS)
        guard PhoneRoot.start(for: ProcessInfo.processInfo.arguments) == .live else { return false }
        return PhoneIdeaLink.write(command)
        #else
        return false
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: H.gap) {
            Text(verbatim: "Setup for \(plan.second.name)")
                .phoneFont(H.rowSize, .semibold).foregroundStyle(C.text)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("tools.plan.title")
            if !plan.steps.isEmpty {
                Text("Copy one command on this iPhone, then run it yourself on \(plan.second.name).")
            } else if !plan.skipped.isEmpty {
                Text("All install steps skipped.")
            } else {
                Text("No install steps identified by these checks.")
            }
            if DashboardCheckRow.rows(plan.first, plan.second).contains(where: { !$0.first.complete || !$0.second.complete }) {
                Text("Some checks are incomplete. Other agents may still need setup.").foregroundStyle(C.amber)
                    .accessibilityIdentifier("tools.plan.incomplete")
            }
            ForEach(Array(plan.steps.enumerated()), id: \.element.id) { index, step in
                Divider()
                Text(verbatim: "\(index + 1). Install \(step.name)")
                    .foregroundStyle(C.text).accessibilityIdentifier("tools.plan.step." + step.id)
                if let warning = step.warning { Text(verbatim: warning).foregroundStyle(C.amber) }
                Text(verbatim: step.command).font(.callout.monospaced())
                ViewThatFits(in: .horizontal) {
                    HStack { copy(step); order(step) }
                    VStack(alignment: .leading) { copy(step); order(step) }
                }
            }
            if let feedback {
                Text(verbatim: feedback).accessibilityIdentifier("tools.plan.feedback")
            }
            ForEach(plan.skipped) { step in
                Button("Restore \(step.name)") { act(.restore(step.id)) }
                    .foregroundStyle(C.accent).frame(minHeight: M.tap)
                    .accessibilityIdentifier("tools.plan.restore." + step.id)
            }
            ForEach(plan.loggedOut, id: \.self) { agent in
                Text("Sign in to \(agent) on \(plan.second.name) for the default account.")
                    .foregroundStyle(C.text).accessibilityIdentifier("tools.plan.login")
            }
            Button("Check again") { act(.check) }
                .foregroundStyle(C.accent).frame(minHeight: M.tap)
                .accessibilityIdentifier("tools.plan.check")
            Text("The Macs may reuse recent checks.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(M.cardInside)
        .background(RoundedRectangle(cornerRadius: M.cardRadius).fill(C.surface))
        .accessibilityElement(children: .contain)
    }

    private func copy(_ step: AgentSetupPlan.Step) -> some View {
        Button("Copy command") { act(.copy(step.id)) }
            .foregroundStyle(C.accent).frame(minHeight: M.tap)
            .accessibilityLabel("Copy \(step.name) install command for \(plan.second.name)")
            .accessibilityIdentifier("tools.plan.copy." + step.id)
    }

    private func order(_ step: AgentSetupPlan.Step) -> some View {
        HStack(spacing: H.gap) {
            ForEach([true, false], id: \.self) { up in
                Button { act(.move(step.id, up: up)) } label: {
                    Image(systemName: up ? "arrow.up" : "arrow.down")
                        .frame(minWidth: M.tap, minHeight: M.tap)
                }
                .disabled((up ? plan.steps.first : plan.steps.last)?.id == step.id)
                .accessibilityLabel(up ? "Move \(step.name) up" : "Move \(step.name) down")
                .accessibilityIdentifier((up ? "tools.plan.up." : "tools.plan.down.") + step.id)
            }
            Button("Skip") { act(.skip(step.id)) }
                .frame(minHeight: M.tap)
                .accessibilityLabel("Skip \(step.name)")
                .accessibilityIdentifier("tools.plan.skip." + step.id)
        }
        .foregroundStyle(C.accent)
    }
}
