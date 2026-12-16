import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home
private typealias Target = PhoneToolsComparisonChecks.Target

struct PhoneToolsComparison: View {
    let model: PhoneModel
    let machines: [PhoneMachineRow]
    @State private var checks = PhoneToolsComparisonChecks()
    @State private var expanded = false
    @State private var differences = false
    @Environment(\.scenePhase) private var phase

    private var options: [Target] { PhoneToolsComparisonChecks.options(machines, model: model) }

    var body: some View {
        Button {
            expanded.toggle()
            if !expanded { checks.clear() }
        } label: {
            Label("Compare agent checks", systemImage: expanded ? "chevron.down" : "chevron.right")
                .foregroundStyle(C.accent)
                .frame(minHeight: PhoneTheme.Metric.tap)
        }
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        .accessibilityIdentifier("tools.compare")
        .onDisappear { checks.clear() }
        .onChange(of: phase) { _, phase in
            if phase != .active { checks.clear() }
        }
        if expanded {
            comparison(options)
                .fixedSize(horizontal: false, vertical: true)
                .onChange(of: options, initial: true) { _, latest in checks.reconcile(latest) }
            Divider()
        }
    }

    @ViewBuilder private func comparison(_ choices: [Target]) -> some View {
        let pair = checks.selection(choices)
        if let left = pair.first, let right = pair.last {
            let results = checks.currentResults(for: pair, machines: machines, model: model)
            let first = results[left.mac.id] ?? left.mac
            let second = results[right.mac.id] ?? right.mac
            let rows = DashboardCheckRow.rows(first, second)
            let review = checks.review(for: pair, machines: machines, model: model)
            Text("Built-in agents last reported for each Mac’s default account.")
            picker("First Mac", left, first: true, choices: choices)
            picker("Second Mac", right, first: false, choices: choices)
            if rows.isEmpty {
                Text("No built-in agents reported.")
            } else {
                Button(checks.busy ? "Checking…" : results.isEmpty ? "Check" : "Refresh") {
                    if let review, expanded { checks.apply(.check, to: review, machines: machines, model: model) }
                }
                .disabled(review == nil || !pair.contains(where: { $0.mac.checks.values.contains(.unchecked) }))
                .frame(minHeight: PhoneTheme.Metric.tap)
                .foregroundStyle(C.accent)
                .accessibilityIdentifier("tools.compare.check")
                if !checks.busy, review == nil {
                    Text("Reconnect both Macs to verify the comparison.")
                }
                if let notice = checks.notice { Text(verbatim: notice) }
                Toggle("Only differences", isOn: $differences)
                    .accessibilityIdentifier("tools.compare.differences")
                if !results.isEmpty, let summary = DashboardCheckRow.setupSummary(from: first, to: second) {
                    Text(verbatim: summary)
                        .foregroundStyle(C.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("tools.compare.setup")
                }
                report(rows, first: first, second: second)
                if let review, let plan = review.plan {
                    PhoneAgentSetupPlan(plan: plan, feedback: review.feedback) { action in
                        if expanded { checks.apply(action, to: review, machines: machines, model: model) }
                    }
                }
            }
        } else {
            Text("Connect two Macs to compare their agent checks.")
        }
    }

    private func picker(_ label: String, _ selected: Target, first: Bool, choices: [Target]) -> some View {
        let revision = checks.revision
        return Menu {
            ForEach(choices.map(\.mac)) { mac in
                Button {
                    guard expanded, checks.revision == revision, choices == options else { return }
                    checks.select(mac.id, first: first, from: choices)
                } label: { Text(verbatim: mac.name) }
            }
        } label: {
            VStack(alignment: .leading) {
                Text(verbatim: label)
                Label(selected.mac.name, systemImage: "chevron.up.chevron.down").foregroundStyle(C.accent)
            }
            .frame(minHeight: PhoneTheme.Metric.tap)
        }
        .disabled(checks.busy)
        .accessibilityLabel(label)
        .accessibilityValue(Text(verbatim: selected.mac.name))
        .accessibilityIdentifier(first ? "tools.compare.first" : "tools.compare.second")
    }

    @ViewBuilder private func report(_ rows: [DashboardCheckRow], first: DashboardCheckMac, second: DashboardCheckMac) -> some View {
        let count = rows.count(where: { $0.result == .different })
        let incomplete = rows.count(where: { $0.result == .incomplete })
        let shown = rows.filter { !differences || $0.result != .same }
        Text("\(count) of \(rows.count) differ · \(incomplete) incomplete")
            .accessibilityIdentifier("tools.compare.summary")
        if shown.isEmpty { Text("No differences in the reported checks.") }
        ForEach(shown) { row in
            VStack(alignment: .leading, spacing: H.gap) {
                Text(verbatim: "\(row.name) · \(row.result.rawValue)")
                    .phoneFont(H.rowSize, .semibold).foregroundStyle(C.text)
                Text(verbatim: "\(first.name) · \(row.first.text)")
                Text(verbatim: "\(second.name) · \(row.second.text)")
                ForEach([first, second]) { mac in
                    if let warning = mac.workspaceWarnings[row.id] {
                        Text(verbatim: warning).foregroundStyle(C.amber)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("tools.compare.row.\(row.id)")
        }
    }
}
