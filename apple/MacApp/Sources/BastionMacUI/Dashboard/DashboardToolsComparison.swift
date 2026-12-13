import BastionKit
import SwiftUI

/// Only the built-in entries have an identity shared by different hosts (part 5, 3.2).
/// In particular, two entries named "Codex" need not even run the same program.
enum DashboardAgentCheck: Equatable {
    case unregistered, unchecked, missing, ambiguous, unknown
    case found(version: String?, login: BNAgentLogin?)

    static func read(_ kind: AgentKind, in agents: [BNAgent], statuses: [String: BNAgentStatus]) -> Self {
        let id = kind.builtInID
        let entries = agents.filter { $0.agentID == id || ($0.builtIn && $0.kind == kind.kind && $0.flavor == kind.flavor) }
        guard let entry = entries.first else { return .unregistered }
        guard entries.count == 1 else { return .ambiguous }
        guard entry.builtIn, entry.agentID == id, entry.kind == kind.kind, entry.flavor == kind.flavor,
              !entry.hasModelProvider else { return .unknown }
        guard let status = statuses[id] else { return .unchecked }
        guard status.agentID == id, !statuses.contains(where: { $0.key != id && $0.value.agentID == id }) else { return .ambiguous }
        guard status.found else { return .missing }
        let login: BNAgentLogin? = kind.kind == .codex ? status.login : nil
        return .found(version: safeVersion(status.version), login: login)
    }

    static func safeVersion(_ value: String) -> String? {
        guard value.utf8.count <= Limits.eventNameMaxBytes, value.wholeMatch(of: /[0-9]+(?:\.[0-9]+)*/) != nil else { return nil }
        return value
    }

    var text: String {
        switch self {
        case .unregistered: return "Not registered"
        case .unchecked: return "Not checked"
        case .missing: return "Not installed"
        case .ambiguous: return "Ambiguous check"
        case .unknown: return "Unverified entry"
        case .found(let version, let login):
            let value = version ?? "Version unknown"
            switch login {
            case nil: return value
            case .loggedIn: return "\(value) · Logged in"
            case .loggedOut: return "\(value) · Not logged in"
            default: return "\(value) · Login unknown"
            }
        }
    }

    var complete: Bool {
        switch self {
        case .missing: true
        case .found(let version, let login): version != nil && (login == nil || login == .loggedIn || login == .loggedOut)
        default: false
        }
    }
}

struct DashboardCheckMac: Equatable, Identifiable {
    let id: String
    let name: String
    let checks: [String: DashboardAgentCheck]

    @MainActor static func connected(in source: DashboardToolsSource) -> [Self] {
        let hosts = source.hosts()
        let byID = Dictionary(grouping: hosts, by: \.chip.id)
        let ready = hosts.filter { host in
            let id = host.chip.id
            return !id.isEmpty && byID[id]?.count == 1 && source.isReady(id)
        }
        let names = ready.map { host -> String in
            let name = host.chip.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !ToolCallText.sensitive(name), PairSheetModel.shown(name) == name,
                  name.rangeOfCharacter(from: CharacterSet(charactersIn: "@/\\:")) == nil else { return "Mac" }
            return name
        }
        let unique = Set(names.map { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current) }).count == names.count
        return ready.enumerated().map { index, host in
            let id = host.chip.id
            let statuses = source.statuses(id)
            var checks: [String: DashboardAgentCheck] = [:]
            for kind in AgentKinds.all where !kind.builtInID.isEmpty {
                checks[kind.builtInID] = .read(kind, in: host.work.agents, statuses: statuses)
            }
            return Self(id: id, name: unique ? names[index] : "\(index + 1) · \(names[index])", checks: checks)
        }
    }
}

struct DashboardCheckPair: Equatable {
    var first: String
    var second: String

    init?(_ macs: [DashboardCheckMac], previous: Self?) {
        guard macs.count > 1 else { return nil }
        let ids = macs.map(\.id)
        let kept = previous.flatMap { ids.contains($0.second) ? $0.second : nil }
        guard let left = previous.flatMap({ ids.contains($0.first) ? $0.first : nil }) ?? ids.first(where: { $0 != kept }),
              let right = kept ?? ids.first(where: { $0 != left }) else { return nil }
        first = left
        second = right
    }

    func selecting(_ id: String, first selectFirst: Bool) -> Self {
        var next = self
        if id == (selectFirst ? second : first) {
            (next.first, next.second) = (second, first)
        } else if selectFirst {
            next.first = id
        } else {
            next.second = id
        }
        return next
    }
}

struct DashboardCheckRow: Identifiable {
    let id: String
    let name: String
    let first: DashboardAgentCheck
    let second: DashboardAgentCheck

    enum Result: String {
        case same = "Same"
        case different = "Different"
        case incomplete = "Incomplete"
    }

    var result: Result {
        if first.complete && second.complete { return first == second ? .same : .different }
        switch (first, second) {
        case (.missing, .found), (.found, .missing): return .different
        case let (.found(left, a), .found(right, b)):
            if let left, let right, left != right { return .different }
            if (a == .loggedIn && b == .loggedOut) || (a == .loggedOut && b == .loggedIn) { return .different }
            return .incomplete
        default: return .incomplete
        }
    }

    static func rows(_ first: DashboardCheckMac, _ second: DashboardCheckMac) -> [Self] {
        AgentKinds.all.compactMap { kind in
            let id = kind.builtInID
            guard let left = first.checks[id], let right = second.checks[id],
                  left != .unregistered || right != .unregistered else { return nil }
            return Self(id: id, name: kind.name, first: left, second: right)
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
                selected = pair.selecting(id, first: first)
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
