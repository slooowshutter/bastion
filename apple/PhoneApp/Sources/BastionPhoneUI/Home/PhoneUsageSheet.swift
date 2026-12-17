import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home
private typealias M = PhoneTheme.Metric

struct PhoneUsageSheet: View {
    let machines: [PhoneMachineRow]
    let source: @MainActor (String) -> PhoneUsageSource?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.timeZone) private var zone
    @Environment(\.locale) private var locale
    @Environment(\.scenePhase) private var phase
    @State var selectedID: String? = nil
    var accountPicker: PhoneAccountPicker?
    var changes: (model: PhoneModel, visible: @MainActor () -> Bool)?
    @State private var changing = Set<UUID>()
    @State private var resetOperation: UUID?
    @State private var period = PhoneUsagePeriod.today
    @State private var choice = PhoneAccountWindow.five
    @State private var refresh: UUID?
    @State private var loader = PhoneUsageLoader()
    @State private var modelsExpanded = false
    @State private var workspaceMeasure: WorkspaceBreakdown.Measure?

    private var selected: PhoneMachineRow? {
        if let selectedID { return machines.first { $0.id == selectedID } }
        return machines.first { $0.link == .connected } ?? machines.first
    }

    var body: some View {
        ScrollViewReader { reader in page(reader) }
    }

    private func page(_ reader: ScrollViewProxy) -> some View {
        let machine = selected
        let host = machine.flatMap { $0.link == .connected ? source($0.id) : nil }
        let request = machine.flatMap { row in
            host.map {
                PhoneUsageLoader.Request(recordID: row.id, period: period, connectionID: $0.connectionID,
                                         refresh: refresh, identity: $0.models?.id)
            }
        }
        return VStack(spacing: 0) {
            HStack(spacing: H.gap) {
                Text("Usage").phoneFont(H.sectionSize, .semibold).foregroundStyle(C.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if request != nil {
                    Button { refresh = UUID() } label: {
                        Image(systemName: "arrow.clockwise")
                            .phoneFont(H.rowSize, .medium)
                            .frame(width: M.tap, height: M.tap)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Refresh usage")
                    .accessibilityIdentifier("usage.refresh")
                }
                Button("Done") { dismiss() }
                    .phoneFont(H.rowSize, .semibold)
                    .frame(minHeight: M.tap)
                    .accessibilityIdentifier("usage.done")
            }
            .padding(.top, M.side)
            .foregroundStyle(C.accent)

            ScrollView {
                VStack(alignment: .leading, spacing: H.gap) {
                    if machines.isEmpty {
                        message("Pair a Mac to see its usage.")
                    } else {
                        Self.machineMenu(machine, in: machines) { selectedID = $0 }
                            .accessibilityIdentifier("usage.machine")
                        if let request, let host {
                            let report = loader.request == request ? loader.report : nil
                            let accounts = report.map { PhoneUsageWarning.accounts($0, host: host) } ?? []
                            if !accounts.isEmpty {
                                allowances(accounts, now: host.now)
                            }
                            if let waiting = host.waiting {
                                PhoneUsageWaitList(now: host.now, model: changes?.model, recordID: request.recordID,
                                    accountNow: {
                                        guard selected?.id == request.recordID, let clock = host.turns?.turnClock?(),
                                              clock.host.recordID == request.recordID else { return nil }
                                        return clock.host.now()
                                    },
                                    accountSummary: { rows in
                                        guard selected?.id == request.recordID,
                                              machines.count(where: { $0.id == request.recordID }) == 1 else { return nil }
                                        return PhoneUsageWarning.waitingAccounts(
                                            rows, on: host, selected: selected,
                                            report: loader.request == request ? loader.report : nil, zone: zone, locale: locale)
                                    }, available: {
                                        changes?.visible() == true && selected?.id == request.recordID &&
                                            period == request.period && refresh == request.refresh &&
                                            changing.isEmpty && resetOperation == nil && accountPicker?.busy != true
                                    }, activity: { track($0, $1) }) {
                                    guard selected?.id == request.recordID else { return nil }
                                    return waiting()
                                }
                                .disabled(resetOperation != nil)
                                .id(request.recordID)
                            }
                            if let report {
                                content(report, accounts: accounts, host: host, reader: reader)
                            } else {
                                ProgressView("Loading usage…")
                                    .frame(maxWidth: .infinity)
                                    .accessibilityIdentifier("usage.loading")
                            }
                        } else if let machine {
                            message(machine.updateLine ?? (machine.link == .connected
                                ? "Waiting for current usage data from this Mac."
                                : "Usage is unavailable until \(machine.machine.name) is connected."))
                        } else {
                            message("This Mac is no longer paired. Choose another Mac.")
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, H.sectionTop)
            }
        }
        .padding(.horizontal, M.side)
        .background(C.bg.ignoresSafeArea())
        .buttonStyle(PhonePlainStyle())
        .presentationDetents([.large])
        .presentationBackground(C.bg)
        .onAppear {
            if selectedID == nil { selectedID = machine?.id }
        }
        .task(id: request) { await loader.load(request, source: host, timeZone: zone) }
        .onChange(of: host?.models?.id) { _, _ in
            modelsExpanded = false
            workspaceMeasure = nil
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet.usage")
    }

    static func machineMenu(
        _ machine: PhoneMachineRow?, in machines: [PhoneMachineRow], select: @escaping @MainActor (String) -> Void
    ) -> some View {
        Menu {
            ForEach(machines) { row in
                Button {
                    select(row.id)
                } label: {
                    let detail = [row.machine.name, row.address, row.stateWord].filter { !$0.isEmpty }.joined(separator: " · ")
                    if row.id == machine?.id {
                        Label(detail, systemImage: "checkmark")
                    } else {
                        Text(verbatim: detail)
                    }
                }
            }
        } label: {
            HStack(spacing: H.gap) {
                Image(systemName: "desktopcomputer").foregroundStyle(machine?.stateColor ?? C.soft)
                Text(verbatim: machine?.machine.name ?? "Choose a Mac").foregroundStyle(C.text)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").foregroundStyle(C.soft)
            }
            .phoneFont(H.rowSize, .medium)
            .padding(.horizontal, M.cardInside)
            .frame(minHeight: H.rowHeight)
            .background(RoundedRectangle(cornerRadius: M.cardRadius).fill(C.surface))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .accessibilityLabel("Machine")
        .accessibilityValue(machine?.spoken ?? "Choose a Mac")
    }

    private func allowances(_ accounts: [PhoneHomeUsageAccount], now: Date) -> some View {
        PhoneAccountTimeline(accounts: accounts, now: now) { now in
            VStack(alignment: .leading, spacing: H.gap) {
                Text(verbatim: PhoneUsageWarning.summary(accounts, now: now))
                    .phoneFont(H.rowSize, .medium).foregroundStyle(C.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("usage.accounts.summary")
                if let week = PhoneUsageWarning.weekly(accounts, now: now) {
                    Text(verbatim: week)
                        .phoneFont(H.detailSize).foregroundStyle(C.body)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("usage.accounts.week")
                }
            }
        }
    }

    @ViewBuilder private func content(
        _ report: PhoneUsageReport, accounts: [PhoneHomeUsageAccount], host: PhoneUsageSource, reader: ScrollViewProxy
    ) -> some View {
        title("Account limits")
        if let error = report.limitsError { message("Couldn’t load limits. " + error) }
        if report.limitsCut { message("Limit history is incomplete. More recent samples may be missing.") }
        if report.limits.isEmpty && report.limitsError == nil && !report.limitsCut {
            message("No account limits reported in the past week.")
        }
        if !accounts.isEmpty {
            let machine = host.models?.id.machine
            let picker = accountPicker.flatMap { picker -> (picker: PhoneAccountPicker, recordID: String)? in
                guard let machine, machine.recordID == selected?.id, host.models?.id == report.limitSource,
                      machine.connection == host.connectionID else { return nil }
                return (picker, machine.recordID)
            }
            PhoneAccountWindows(
                accounts: accounts, host: host, scope: "usage.accounts", choice: $choice, priority: picker,
                modeAvailable: { [revision = report.historyRevision] in
                    guard changes?.visible() == true, changing.isEmpty, let machine, selected?.id == machine.recordID,
                          let revision, loader.report?.historyRevision == revision, loader.request?.period == period,
                          loader.request?.refresh == refresh, let models = host.models,
                          models.id == loader.report?.limitSource else { return false }
                    return models.current()
                }, showAllowances: true,
                splitRevision: report.splitRevision(on: host, selected: selected?.id))
                .disabled(resetOperation != nil)
                .id(machine?.connection)
                .padding(M.cardInside)
                .background(RoundedRectangle(cornerRadius: M.cardRadius).fill(C.surface))
        }

        if let verified = host.models?.id, verified == report.limitSource, verified.machine.recordID == selected?.id,
           let resolve = host.accountSwitch {
            let targets = host.organizations.compactMap { resolve($0.organizationID) }
            if !targets.isEmpty {
                title("Switch accounts at the limit")
                message("When enabled, eligible chats can continue on another account at a limit. When an agent restarts it may return to an earlier account.")
                ForEach(targets, id: \.policy.id) { target in
                    PhoneAccountSwitch(target: target, activity: { track($0, $1) }) {
                        guard selected?.id == verified.machine.recordID else { return nil }
                        return resolve(target.policy.id)
                    }
                    .disabled(resetOperation != nil || accountPicker?.newChats.busy == true)
                }
                .id(verified.machine.recordID)
            }
        }

        restartDefaults(report, host: host)

        HStack(spacing: 0) {
            ForEach(PhoneUsagePeriod.allCases, id: \.self) { choice in
                let active = period == choice
                Button {
                    period = choice
                } label: {
                    Text(choice.rawValue)
                        .phoneFont(H.rowSize, .medium)
                        .foregroundStyle(active ? C.text : C.soft)
                        .frame(maxWidth: .infinity, minHeight: M.tap)
                        .background(RoundedRectangle(cornerRadius: M.cardRadius).fill(active ? C.surface : .clear))
                        .contentShape(Rectangle())
                }
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityIdentifier(choice == .today ? "usage.today" : "usage.week")
            }
        }
        .background(RoundedRectangle(cornerRadius: M.cardRadius).fill(C.sunk))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Period")
        .accessibilityIdentifier("usage.period")
        let current = report.models?.matches(host, recordID: selected?.id, period: period) == true && host.models?.current() == true
        if current, let request = report.models, let source = host.models {
            PhoneModelSpend(source: source, request: request, expanded: $modelsExpanded,
                            footer: modelFooter(report, request: request, source: source))
                .id(request.attempt)
            if report.tokensError == nil, let target = report.daily, let daily = host.daily {
                PhoneUsageDaily(source: daily, target: target, request: request) {
                    guard let row = selected, row.id == target.link.source.recordID,
                          period == target.period, loader.request?.refresh == refresh,
                          loader.report?.daily == target else { return nil }
                    return row
                }
                .id(request.attempt)
            }
        }
        let names = report.workspaceNames(in: host.workspaces)
        let visit = turns(report)
        let activity: [String: WorkspaceUsageActivity] = phase == .active && current && workspaceMeasure != nil
            ? visit?.activity(names: names) ?? [:] : [:]
        let live = activity.values.contains { $0.running > 0 }
        let heading = workspaceMeasure == nil ? "Tokens by workspace" : period.rawValue + " by workspace"
        title(live ? heading + " · Live activity" : heading)
            .accessibilityIdentifier("usage.workspace.header")
        if let error = report.tokensError { message("Couldn’t load all tokens. " + error) }
        if report.tokensCut { message("The report is incomplete. Some workspaces may be missing.") }
        if report.workspaces.isEmpty && report.tokensError == nil && !report.tokensCut {
            message("No usage reported for this period.")
        }
        if let data = report.breakdown, !report.workspaces.isEmpty {
            if current || (host.models == nil && report.limitSource == nil) {
                PhoneWorkspaceBreakdown(data: data, names: names, verified: current, reader: reader,
                                        measure: $workspaceMeasure, turns: visit, activity: activity)
            } else {
                message("Refresh to see workspace usage for the current period.")
            }
        }
    }

    @ViewBuilder private func restartDefaults(_ report: PhoneUsageReport, host: PhoneUsageSource) -> some View {
        if phase == .active, changes?.visible() != false, let machine = selected,
           let verified = host.models?.id, verified == report.limitSource, verified.machine.recordID == machine.id,
           let revision = report.historyRevision, let resolve = host.resetDefaults,
           let targets = resolve(machine), !targets.isEmpty {
            title("Automatically restart after a limit")
            message("A chat’s own choice takes priority over the default. Turning this on won’t schedule a restart for chats already waiting without one.")
            let order = targets.map(\.policy.id)
            ForEach(targets, id: \.policy.id) { target in
                let policy = target.policy
                let current: @MainActor () -> ResetWindowEditor.Target? = {
                    guard changes?.visible() != false, let selected, selected.id == machine.id,
                          loader.report?.historyRevision == revision, loader.request?.refresh == refresh,
                          loader.request?.period == period, let live = resolve(selected),
                          live.map(\.policy.id) == order else { return nil }
                    return live.first { $0.policy.id == policy.id }
                }
                VStack(alignment: .leading, spacing: H.gap) {
                    PhoneUsageToggle<ResetDefault>(
                        target: target, current: current, scope: "usage.reset", label: policy.owner.name,
                        spoken: "Automatically restart after a limit for \(policy.owner.name) on \(target.machine)",
                        question: "Change the automatic restart default?",
                        notice: { "Automatic restarts are \(policy.automatic ? "on" : "off") by default for \(policy.owner.name)." },
                        activity: { track($0, $1) })
                    .disabled(resetOperation != nil || accountPicker?.newChats.busy == true)
                    if let changes {
                        PhoneResetWindow(target: target, operation: $resetOperation) {
                            guard phase == .active, changes.visible(), changing.isEmpty, accountPicker?.busy != true,
                                  machines.count(where: { $0.id == machine.id }) == 1,
                                  host.models?.current() == true else { return nil }
                            return current()
                        }
                    }
                }
                .padding(M.cardInside)
                .background(C.surface, in: RoundedRectangle(cornerRadius: M.cardRadius))
            }
            .id(order)
            .id(revision)
        }
    }

    private func modelFooter(
        _ report: PhoneUsageReport, request: PhoneModelSpendSource.Request, source: PhoneModelSpendSource
    ) -> SpendFooter? {
        guard request.period == .today, request.id.epoch != nil, let read = source.toolCalls,
              report.tokensError == nil, let data = report.breakdown else { return nil }
        let current: @MainActor () -> Bool = {
            modelsExpanded && phase == .active && changes?.visible() != false && period == request.period
                && zone == request.zone && selected?.id == request.id.machine.recordID
                && loader.request?.refresh == refresh && loader.report?.historyRevision == request.attempt
                && loader.report?.models?.attempt == request.attempt && loader.report?.limitSource == request.id
                && source.current()
        }
        guard current() else { return nil }
        return SpendFooter(data) {
            guard !Task.isCancelled, current() else { throw CancellationError() }
            let count = try await read(request)
            guard !Task.isCancelled, current() else { throw CancellationError() }
            return count
        }
    }

    private func turns(_ report: PhoneUsageReport) -> PhoneWorkspaceTurns? {
        guard !report.tokensCut, report.tokensError == nil, let changes, let source = report.turns,
              let request = report.models, report.historyRevision == request.attempt, request.zone == zone
        else { return nil }
        return PhoneWorkspaceTurns(source: source, request: request, workspaces: report.workspaceSnapshot) {
            guard changes.visible(), let row = selected, row.id == request.id.machine.recordID,
                  period == request.period, refresh == loader.request?.refresh,
                  let shown = loader.report, shown.historyRevision == request.attempt,
                  shown.models?.attempt == request.attempt, shown.turns?.link == source.link else { return nil }
            return row
        }
    }

    private func track(_ id: UUID, _ busy: Bool) {
        if busy { changing.insert(id) }
        else { changing.remove(id) }
    }

    private func title(_ text: String) -> some View {
        Text(text).phoneFont(H.sectionSize, .semibold).foregroundStyle(C.text)
            .padding(.top, H.gap)
            .accessibilityAddTraits(.isHeader)
    }

    private func message(_ text: String) -> some View {
        Text(verbatim: text).phoneFont(H.rowSize).foregroundStyle(C.soft)
            .fixedSize(horizontal: false, vertical: true)
    }
}
