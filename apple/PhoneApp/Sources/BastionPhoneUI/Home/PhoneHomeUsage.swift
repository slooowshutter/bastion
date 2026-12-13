import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home
private typealias M = PhoneTheme.Metric

struct PhoneHomeUsageAccount: Identifiable {
    struct ID: Hashable {
        let kind: String
        let name: String
    }

    let id: ID
    let title: String
    let organization: String?
    var windows: [PhoneUsageReport.Limit]

    /// The report already orders windows by agent, account and window on one machine.
    static func rows(_ report: PhoneUsageReport, organizations: [BNOrganization]) -> [Self] {
        var rows: [Self] = []
        for limit in report.limits {
            let id = ID(kind: limit.id.kind, name: limit.id.account)
            if rows.last?.id == id {
                rows[rows.count - 1].windows.append(limit)
                continue
            }
            let owners = organizations.filter { organization in
                !id.kind.isEmpty && !id.name.isEmpty && organization.accounts.contains { $0.agent == id.kind && $0.name == id.name }
            }
            let organization = owners.count == 1 ? owners.first?.name : nil
            rows.append(Self(id: id, title: limit.id.title, organization: organization, windows: [limit]))
        }
        return rows
    }
}

struct PhoneHomeUsage: View {
    let machines: [PhoneMachineRow]
    let shown: Bool
    let source: @MainActor (String) -> PhoneUsageSource?
    let settings: @MainActor () -> Void

    @State private var selectedID: String?
    @State private var refresh: UUID?
    @State private var loader = PhoneUsageLoader()

    private var selection: (PhoneMachineRow?, PhoneUsageSource?) {
        if let selectedID {
            let machine = machines.first { $0.id == selectedID }
            return (machine, shown && machine?.link == .connected ? source(selectedID) : nil)
        }
        // While Macs are reconnecting, wait for the first one with a current snapshot.
        if shown {
            for machine in machines where machine.link == .connected {
                if let host = source(machine.id) { return (machine, host) }
            }
        }
        return (machines.first { $0.link == .connected } ?? machines.first, nil)
    }

    var body: some View {
        let (machine, host) = selection
        let request = machine.flatMap { row in
            host.map { PhoneUsageLoader.Request(recordID: row.id, period: nil, connectionID: $0.connectionID, refresh: refresh) }
        }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: H.gap) {
                Text("Usage").phoneFont(H.sectionSize, .semibold).foregroundStyle(C.text).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if request != nil {
                    Button { refresh = UUID() } label: {
                        Image(systemName: "arrow.clockwise")
                            .phoneFont(H.rowSize, .medium)
                            .frame(width: M.tap, height: M.tap)
                            .contentShape(Rectangle())
                    }
                    .disabled(loader.report == nil)
                    .accessibilityLabel("Refresh limits")
                    .accessibilityIdentifier("home.usage.refresh")
                }
                Button("Settings", action: settings)
                    .phoneFont(H.rowSize, .medium)
                    .frame(minHeight: M.tap)
                    .accessibilityIdentifier("home.usage.settings")
            }
            .foregroundStyle(C.accent)

            VStack(alignment: .leading, spacing: H.gap) {
                if machines.count > 1 || (machine == nil && !machines.isEmpty) {
                    PhoneUsageSheet.machineMenu(machine, in: machines) { selectedID = $0 }
                        .accessibilityIdentifier("home.usage.machine")
                } else if let machine {
                    Text(verbatim: machine.machine.name).phoneFont(H.detailSize, .medium).foregroundStyle(C.soft)
                }
                if let request, let host {
                    if loader.request == request, let report = loader.report {
                        content(report, host: host)
                    } else {
                        ProgressView("Loading limits…").frame(maxWidth: .infinity)
                    }
                } else if shown {
                    if let machine {
                        message(machine.updateLine ?? (machine.link == .connected
                            ? "Waiting for the latest account data."
                            : "Connect to \(machine.machine.name) to see its limits."))
                    } else {
                        message(machines.isEmpty ? "Pair a Mac to see its usage." : "This Mac is no longer paired. Choose another Mac.")
                    }
                }
            }
            .padding(H.gap)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: H.cardRadius).fill(C.surface))
            .overlay(RoundedRectangle(cornerRadius: H.cardRadius).stroke(C.line))
        }
        .buttonStyle(PhonePlainStyle())
        .onChange(of: request?.recordID, initial: true) { _, ready in
            if selectedID == nil, let ready { selectedID = ready }
        }
        .task(id: request) { await loader.load(request, source: host) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.usage")
    }

    @ViewBuilder private func content(_ report: PhoneUsageReport, host: PhoneUsageSource) -> some View {
        if let error = report.limitsError {
            message("Couldn’t load limits. " + error)
        } else if report.limitsCut {
            message("Limit history is incomplete. More recent readings may be missing.")
        } else if report.limits.isEmpty {
            message("No account limits reported in the past week.")
        }
        let accounts = PhoneHomeUsageAccount.rows(report, organizations: host.organizations)
        // Expire only the displayed readings at the reported reset times, without another host request.
        let local = Date()
        let offset = host.now.timeIntervalSince(local)
        let resets = report.limits.compactMap(\.reset).filter { $0 > host.now }.map { $0.addingTimeInterval(-offset) }.sorted()
        TimelineView(.explicit([local] + resets)) { time in
            VStack(alignment: .leading, spacing: H.gap) {
                ForEach(accounts) { account in
                    PhoneHairline()
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: H.gap) { accountTitle(account) }
                        VStack(alignment: .leading) { accountTitle(account) }
                    }
                    .accessibilityElement(children: .combine)
                    ForEach(account.windows) { limit in
                        PhoneHomeUsageMeter(limit: limit, now: time.date.addingTimeInterval(offset))
                    }
                }
            }
        }
    }

    @ViewBuilder private func accountTitle(_ account: PhoneHomeUsageAccount) -> some View {
        Text(verbatim: account.title).phoneFont(H.rowSize, .semibold).foregroundStyle(C.text)
        if let organization = account.organization, !organization.isEmpty {
            Text(verbatim: organization).phoneFont(H.detailSize).foregroundStyle(C.soft)
        }
    }

    private func message(_ text: String) -> some View {
        Text(verbatim: text).phoneFont(H.rowSize).foregroundStyle(C.soft)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("home.usage.note")
    }
}

struct PhoneHomeUsageMeter: View {
    let limit: PhoneUsageReport.Limit
    let now: Date

    var title: String {
        switch limit.id.name {
        case "session": "5-hour window"
        case "weekly_all": "This week"
        case "": "Unknown window"
        default: UsageBoard.windowTitle(limit.id.name)
        }
    }

    private var expired: Bool { limit.expired || limit.reset.map { $0 <= now } == true }
    var percent: Double? { expired ? nil : limit.percent }
    var reading: String {
        if let percent { return "\(percent.formatted())% used" }
        return expired ? "Awaiting update" : "Not reported"
    }

    var reset: String {
        guard let date = limit.reset else { return "Reset time not reported" }
        let time = date.formatted(date: .abbreviated, time: .shortened)
        return expired ? "Reset \(time)" : "Resets \(time)"
    }

    static func tint(_ percent: Double) -> Color {
        if percent >= Double(UsageMeterThresholds.redFrom) { return C.del }
        if percent >= Double(UsageMeterThresholds.orangeFrom) { return C.orange }
        return C.accent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) {
            ViewThatFits(in: .horizontal) {
                HStack { label; Spacer(minLength: H.gap); value }
                VStack(alignment: .leading) { label; value }
            }
            if let percent {
                GeometryReader { bounds in
                    Capsule().fill(C.line).overlay(alignment: .leading) {
                        Capsule().fill(Self.tint(percent)).frame(width: bounds.size.width * min(percent / 100, 1))
                    }
                }
                .frame(height: M.hostDotSmall)
                .accessibilityHidden(true)
            }
            Text(reset).phoneFont(H.detailSize).foregroundStyle(C.soft).fixedSize(horizontal: false, vertical: true)
        }
        .phoneFont(H.detailSize)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home.usage.window")
    }

    private var label: some View { Text(verbatim: title).foregroundStyle(C.body) }
    private var value: some View { Text(reading).monospacedDigit().foregroundStyle(C.soft) }
}
