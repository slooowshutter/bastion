import BastionKit
import SwiftUI

extension DashboardCheckMac {
    @MainActor static func connected(in source: DashboardToolsSource) -> [Self] {
        let hosts = source.hosts()
        let byID = Dictionary(grouping: hosts, by: \.chip.id)
        let ready = hosts.filter { host in
            let id = host.chip.id
            return !id.isEmpty && byID[id]?.count == 1 && source.isReady(id)
        }
        let names = Self.names(ready.map(\.chip.name))
        return zip(ready, names).map { host, name in
            let mac = Self(id: host.chip.id, name: name, agents: host.work.agents, statuses: source.statuses(host.chip.id))
            guard mac.checks.values.contains(.missing), source.hasCurrentWork(mac.id) else { return mac }
            return mac.withWorkspaceWarnings(in: host.work)
        }
    }
}

struct DashboardToolsComparison: View {
    @ObservedObject var source: DashboardToolsSource
    let look: DashboardLook
    let width: CGFloat
    @State private var selected: DashboardCheckPair?
    @State private var differences = false

    private var wide: Bool { width >= DashboardToolsMetrics.cardsTwoFrom }

    var body: some View {
        let macs = source.checkMacs
        VStack(alignment: .leading, spacing: DashboardToolsMetrics.gap) {
            Text("Compare agent checks").font(look.ui(DashboardMetrics.bodyFont, .semibold)).foregroundStyle(look.strong)
            if let pair = DashboardCheckPair(macs, previous: selected),
               let left = macs.first(where: { $0.id == pair.first }),
               let right = macs.first(where: { $0.id == pair.second }) {
                Text("Built-in agents as last reported on each Mac. Login reflects the account checked there.")
                let choices = wide ? AnyLayout(HStackLayout(spacing: DashboardToolsMetrics.gap)) : AnyLayout(VStackLayout(alignment: .leading))
                choices {
                    picker("First Mac", first: true, pair: pair, options: macs)
                    picker("Second Mac", first: false, pair: pair, options: macs)
                }
                report(left, right)
                if let setup = source.setup, let model = source.hub?.owner {
                    DashboardAgentSetupPlan(checks: setup, model: model, pair: pair, name: right.name)
                }
            } else {
                Text("Connect two Macs to compare their last reported agent checks.")
            }
        }
        .font(look.ui(DashboardMetrics.smallFont))
        .foregroundStyle(look.soft)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(DashboardToolsMetrics.pad)
        .dashboardCard(look)
        .onAppear { source.watchChecks(true) }
        .onDisappear { source.watchChecks(false) }
        .onChange(of: macs.map(\.id)) { _, _ in selected = DashboardCheckPair(macs, previous: selected) }
    }

    private func picker(_ label: String, first: Bool, pair: DashboardCheckPair, options: [DashboardCheckMac]) -> some View {
        let selection = Binding<String>(
            get: { first ? pair.first : pair.second },
            set: { id in
                source.refreshChecks()
                guard options == source.checkMacs, options.contains(where: { $0.id == id }),
                      DashboardCheckPair(options, previous: selected) == pair else { return }
                let next = pair.selecting(id, first: first)
                source.setup?.select(next)
                selected = next
            })
        return Picker(label, selection: selection) {
            ForEach(options) { mac in Text(verbatim: mac.name).tag(mac.id) }
        }
        .pickerStyle(.menu)
        .accessibilityLabel(label)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func report(_ left: DashboardCheckMac, _ right: DashboardCheckMac) -> some View {
        let rows = DashboardCheckRow.rows(left, right)
        if rows.isEmpty {
            Text("No built-in agents reported. Check these Macs in Agents settings.")
        } else {
            let count = rows.filter { $0.result == .different }.count
            let incomplete = rows.filter { $0.result == .incomplete }.count
            let visible = rows.filter { !differences || $0.result != .same }
            DashboardFlow(spacing: DashboardToolsMetrics.gap, lineSpacing: DashboardToolsMetrics.gap) {
                HStack {
                    Text("Only differences").accessibilityHidden(true)
                    ProjectsSwitch(id: "dashboard.tools.differences", on: differences, label: "Only differences", enabled: true) {
                        differences = $0
                    }
                    .frame(width: SettingsMetrics.switchWidth, height: SettingsMetrics.switchHeight)
                }
                Text("\(count) of \(rows.count) differ · \(incomplete) incomplete")
            }
            if visible.isEmpty {
                Text("No differences in the reported checks.")
            }
            if let summary = DashboardCheckRow.setupSummary(from: left, to: right) {
                Text(verbatim: summary)
                    .foregroundStyle(look.strong)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("dashboard.tools.setup")
            }
            ForEach(visible) { row in
                Divider()
                let columns = wide ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: DashboardToolsMetrics.gap))
                    : AnyLayout(VStackLayout(alignment: .leading))
                columns {
                    HStack {
                        Text(verbatim: row.name).font(look.ui(DashboardMetrics.bodyFont, .medium)).foregroundStyle(look.strong)
                        Text(row.result.rawValue).foregroundStyle(row.result == .different ? look.amber : look.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    cell(row.first, host: left.name)
                    cell(row.second, host: right.name)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(row.name), \(row.result.rawValue), \(left.name), \(row.first.text), \(right.name), \(row.second.text)")
                ForEach([left, right]) { mac in
                    if let warning = mac.workspaceWarnings[row.id] {
                        Text(verbatim: warning)
                            .foregroundStyle(look.amber)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func cell(_ check: DashboardAgentCheck, host: String) -> some View {
        VStack(alignment: .leading) {
            Text(verbatim: host).foregroundStyle(look.muted)
            Text(verbatim: check.text).foregroundStyle(look.strong)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
