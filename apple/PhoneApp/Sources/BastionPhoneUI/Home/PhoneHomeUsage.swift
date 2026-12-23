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
    var usageNote: String?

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
    /// Settings uses the same limits-only query and shows just the Claude accounts.
    let settings: (@MainActor () -> Void)?
    var accountPicker: PhoneAccountPicker?
    var accountVisible: (@MainActor () -> Bool)?
    var spending: [String: PhoneToday.Spend] = [:]

    @Environment(\.phoneUsageMachine) private var sharedMachine
    @Environment(\.timeZone) private var zone
    @State private var localID: String?
    @State private var choice = PhoneAccountWindow.five
    @State private var refresh: UUID?
    @State private var loader = PhoneUsageLoader()

    private var machineID: Binding<String?> { sharedMachine ?? $localID }
    private var scope: String { settings == nil ? "settings.accounts" : PhoneHomeUsageMeter.homeScope }

    private func ready(_ record: String) -> PhoneUsageSource? {
        guard machines.count(where: { $0.id == record }) == 1, let host = source(record),
              host.currentLimits(on: record) else { return nil }
        return host
    }

    private var selection: (PhoneMachineRow?, PhoneUsageSource?) {
        if let selectedID = machineID.wrappedValue {
            let machine = machines.first { $0.id == selectedID }
            return (machine, shown && machine?.link == .connected ? ready(selectedID) : nil)
        }
        // While Macs are reconnecting, wait for the first one with a current snapshot.
        if shown {
            for machine in machines where machine.link == .connected {
                if let host = ready(machine.id) { return (machine, host) }
            }
        }
        return (machines.first { $0.link == .connected } ?? machines.first, nil)
    }

    private func settingsAction(_ machine: PhoneMachineRow?, host: PhoneUsageSource?) -> (@MainActor () -> Void)? {
        guard let settings else { return nil }
        return {
            guard shown else { return }
            guard let record = machine?.id else {
                if machines.isEmpty && machineID.wrappedValue == nil { settings() }
                return
            }
            guard !record.isEmpty, machines.count(where: { $0.id == record }) == 1,
                  machineID.wrappedValue == record || (host == nil && machineID.wrappedValue == nil) else { return }
            if let host {
                guard host.currentLimits(on: record), let live = ready(record),
                      live.homeLimits?.id == host.homeLimits?.id, live.connectionID == host.connectionID,
                      live.organizations == host.organizations, live.activeClaude == host.activeClaude else { return }
            }
            settings()
        }
    }

    var body: some View {
        let (machine, host) = selection
        let openSettings = settingsAction(machine, host: host)
        let request = machine.flatMap { row in
            host.map {
                PhoneUsageLoader.Request(recordID: row.id, period: nil, connectionID: $0.connectionID, refresh: refresh,
                                         identity: $0.homeLimits?.id)
            }
        }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: H.gap) {
                Text(settings == nil ? "Claude accounts" : "Usage")
                    .phoneFont(H.sectionSize, .semibold).foregroundStyle(C.text).accessibilityAddTraits(.isHeader)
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
                    .accessibilityIdentifier(scope + ".refresh")
                }
                if let openSettings {
                    Button("Settings", action: openSettings)
                        .phoneFont(H.rowSize, .medium)
                        .frame(minHeight: M.tap)
                        .disabled(!shown || (machine == nil && !machines.isEmpty))
                        .accessibilityIdentifier("home.usage.settings")
                }
            }
            .foregroundStyle(C.accent)

            VStack(alignment: .leading, spacing: H.gap) {
                if machines.count > 1 || (machine == nil && !machines.isEmpty) {
                    PhoneUsageSheet.machineMenu(machine, in: machines) { machineID.wrappedValue = $0 }
                        .accessibilityIdentifier(scope + ".machine")
                } else if let machine {
                    Text(verbatim: machine.machine.name).phoneFont(H.detailSize, .medium).foregroundStyle(C.soft)
                }
                if let request, let host {
                    if settings != nil, let spend = spending[request.recordID]?.line(on: host, now: Date(), zone: zone) {
                        Text(verbatim: spend)
                            .phoneFont(H.rowSize, .medium).foregroundStyle(C.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("home.usage.today")
                        PhoneHairline()
                    }
                    if loader.request == request, let report = loader.report {
                        content(report, host: host, recordID: request.recordID, openSettings: openSettings)
                        if settings != nil {
                            PhoneWorkspaceSpend(source: host, recordID: request.recordID, refresh: request.refresh)
                        }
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
            if machineID.wrappedValue == nil, let ready { machineID.wrappedValue = ready }
        }
        .task(id: request) { await loader.load(request, source: host) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(scope)
    }

    @ViewBuilder private func content(
        _ report: PhoneUsageReport, host: PhoneUsageSource, recordID: String, openSettings: (@MainActor () -> Void)?
    ) -> some View {
        let accounts = settings == nil
            ? PhoneHomeUsageAccount.claudeRows(report, organizations: host.organizations, source: host)
            : PhoneUsageWarning.homeAccounts(report, host: host)
        if let error = report.limitsError {
            message("Couldn’t load limits. " + error)
        } else if report.limitsCut {
            message("Limit history is incomplete. More recent readings may be missing.")
        } else if accounts.isEmpty {
            message(settings == nil ? "No Claude accounts reported on this Mac." : "No account limits reported in the past week.")
        }
        if !accounts.isEmpty {
            PhoneAccountWindows(
                accounts: accounts, host: host, scope: scope, choice: $choice,
                settings: report.limitsCut || report.limitsError != nil ? nil : openSettings,
                priority: accountPicker.map { ($0, recordID) },
                modeAvailable: { [request = loader.request] in
                    guard accountVisible?() == true, machineID.wrappedValue == recordID,
                          let request, request.recordID == recordID, request.refresh == refresh,
                          loader.request == request, let visit = request.identity,
                          loader.report?.limitSource == visit, host.homeLimits?.id == visit else { return false }
                    return host.currentLimits(on: recordID)
                })
        }
    }

    private func message(_ text: String) -> some View {
        Text(verbatim: text).phoneFont(H.rowSize).foregroundStyle(C.soft)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(scope + ".note")
    }
}

struct PhoneHomeUsageMeter: View {
    let limit: PhoneUsageReport.Limit
    let now: Date
    var prominent = false
    static let homeScope = "home.usage"
    var scope = Self.homeScope
    var settings: (@MainActor () -> Void)? = nil
    var allowance: PhoneUsageWarning?
    var countdownLocale: Locale?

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

    func updatingReset(at time: Date?, locale: Locale, zone: TimeZone = .current) -> Self {
        guard let time, time >= now, let point = limit.point,
              point.kind == limit.id.kind, point.account.utf8.elementsEqual(limit.id.account.utf8),
              point.tsMs > 0, point.tsMs >= PhoneUsageRange(.week, now: time, timeZone: zone).limitsFromMs,
              Date(timeIntervalSince1970: Double(point.tsMs) / 1000) <= time,
              limit.id.name.utf8.elementsEqual(point.window.utf8), limit.percent == point.usedPercent,
              limit.reset == Date(timeIntervalSince1970: Double(point.resetsAtMs) / 1000) else { return self }
        return Self(limit: limit, now: time, prominent: prominent, scope: scope, settings: settings,
                    allowance: PhoneUsageWarning(limit, now: time), countdownLocale: locale)
    }

    var reset: String {
        guard let date = limit.reset else { return "Reset time not reported" }
        let time = date.formatted(date: .abbreviated, time: .shortened)
        if expired { return "Reset \(time)" }
        guard let countdownLocale, allowance != nil else { return "Resets \(time)" }
        let seconds = date.timeIntervalSince(now)
        let minutes = Measurement(value: seconds, unit: UnitDuration.seconds).converted(to: .minutes)
        let remaining = minutes.value < 1 ? "<1 min" : Duration.seconds(seconds).formatted(
            .units(allowed: [.days, .hours, .minutes], width: .abbreviated, maximumUnitCount: 2,
                   fractionalPart: .hide(rounded: .down)).locale(countdownLocale))
        return "Resets \(time) (in \(remaining))"
    }

    static func tint(_ percent: Double) -> Color {
        if percent >= Double(UsageMeterThresholds.redFrom) { return C.del }
        if percent >= Double(UsageMeterThresholds.orangeFrom) { return C.orange }
        return C.accent
    }

    var remaining: String? {
        guard limit.id.name == PhoneAccountWindow.five.rawValue, let percent, percent.isFinite, percent >= 0,
              let reset = limit.reset, reset > now else { return nil }
        return "\(max(0, 100 - percent).formatted())% left"
    }

    var body: some View {
        if let settings, let remaining, let percent {
            Button(action: settings) {
                HStack(spacing: H.gap) {
                    VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) {
                        label.phoneFont(H.detailSize, .medium)
                        Text(verbatim: remaining)
                            .phoneFont(H.titleSize, .bold)
                            .monospacedDigit()
                            .foregroundStyle(C.text)
                        Text(reset).phoneFont(H.detailSize).foregroundStyle(C.soft)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(spacing: PhoneTheme.Workspaces.rowLineGap) {
                        PhoneUsageRing(used: percent / 100)
                        Text("used").phoneFont(H.detailSize, .medium).foregroundStyle(C.soft)
                    }
                    .fixedSize()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityLabel(Text(verbatim: [limit.id.title, title, remaining, reading, reset].joined(separator: ", ")))
            .accessibilityHint("Opens Settings on this Mac’s accounts")
            .accessibilityIdentifier(scope + ".window")
        } else if let settings, limit.id.name == PhoneAccountWindow.week.rawValue, allowance != nil {
            Button(action: settings) {
                meter.contentShape(Rectangle())
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityLabel(meterLabel)
            .accessibilityHint("Opens Settings on this Mac’s accounts")
            .accessibilityIdentifier(scope + ".window")
        } else {
            meter.accessibilityElement(children: .ignore)
                .accessibilityLabel(meterLabel)
                .accessibilityIdentifier(scope + ".window")
        }
    }

    private var meterLabel: Text {
        Text(verbatim: [title, reading, allowance?.text, reset].compactMap { $0 }.joined(separator: ", "))
    }

    private var meter: some View {
        VStack(alignment: .leading, spacing: PhoneTheme.Workspaces.rowLineGap) {
            ViewThatFits(in: .horizontal) {
                HStack { label; Spacer(minLength: H.gap); value }
                VStack(alignment: .leading) { label; value }
            }
            if let percent {
                GeometryReader { bounds in
                    Capsule().fill(C.line).overlay(alignment: .leading) {
                        Capsule().fill(meterColor(percent)).frame(width: bounds.size.width * min(percent / 100, 1))
                    }
                }
                .frame(height: M.hostDotSmall)
                .accessibilityHidden(true)
            }
            if let allowance {
                Text(verbatim: allowance.text).monospacedDigit()
                    .foregroundStyle(allowanceColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(reset).phoneFont(H.detailSize).foregroundStyle(C.soft).fixedSize(horizontal: false, vertical: true)
        }
        .phoneFont(prominent ? H.rowSize : H.detailSize, prominent ? .semibold : .regular)
    }

    func meterColor(_ percent: Double) -> Color {
        if scope != Self.homeScope, case .low = allowance { return C.amber }
        return Self.tint(percent)
    }

    private var allowanceColor: Color {
        switch allowance {
        case .low: C.amber
        case .reached: C.del
        default: prominent ? C.text : C.soft
        }
    }

    private var label: some View { Text(verbatim: title).foregroundStyle(C.body) }
    private var value: some View {
        HStack(spacing: PhoneTheme.Workspaces.rowLineGap) {
            switch allowance {
            case .low, .reached:
                Circle().fill(allowanceColor).frame(width: M.hostDotSmall, height: M.hostDotSmall)
            default:
                EmptyView()
            }
            Text(reading).monospacedDigit()
        }
        .foregroundStyle(allowanceColor)
    }
}
