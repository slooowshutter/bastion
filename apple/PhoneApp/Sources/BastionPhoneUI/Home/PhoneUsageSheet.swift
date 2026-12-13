import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home
private typealias M = PhoneTheme.Metric

struct PhoneUsageSheet: View {
    let machines: [PhoneMachineRow]
    let source: @MainActor (String) -> PhoneUsageSource?

    @Environment(\.dismiss) private var dismiss
    @State private var selectedID: String?
    @State private var period = PhoneUsagePeriod.today
    @State private var refresh: UUID?
    @State private var loader = PhoneUsageLoader()

    private var selected: PhoneMachineRow? {
        if let selectedID { return machines.first { $0.id == selectedID } }
        return machines.first { $0.link == .connected } ?? machines.first
    }

    var body: some View {
        let machine = selected
        let host = machine.flatMap { $0.link == .connected ? source($0.id) : nil }
        let request = machine.flatMap { row in
            host.map { PhoneUsageLoader.Request(recordID: row.id, period: period, connectionID: $0.connectionID, refresh: refresh) }
        }
        VStack(spacing: 0) {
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
                        if let request {
                            if let report = loader.report, loader.request == request {
                                content(report)
                            } else {
                                ProgressView("Loading usage…")
                                    .frame(maxWidth: .infinity)
                                    .accessibilityIdentifier("usage.loading")
                            }
                        } else if let machine {
                            message(machine.updateLine ?? "Usage is unavailable until \(machine.machine.name) is connected.")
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
        .task(id: request) { await loader.load(request, source: host) }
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

    @ViewBuilder private func content(_ report: PhoneUsageReport) -> some View {
        title("Account limits")
        if let error = report.limitsError { message("Couldn’t load limits. " + error) }
        if report.limitsCut { message("Limit history is incomplete. More recent samples may be missing.") }
        if report.limits.isEmpty && report.limitsError == nil && !report.limitsCut {
            message("No account limits reported in the past week.")
        }
        ForEach(report.limits) { limit in limitCard(limit) }

        title("Tokens by workspace")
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
        if let error = report.tokensError { message("Couldn’t load all tokens. " + error) }
        if report.tokensCut { message("The report is incomplete. Some workspaces may be missing.") }
        if report.workspaces.isEmpty && report.tokensError == nil && !report.tokensCut {
            message("No usage reported for this period.")
        }
        LazyVStack(spacing: 0) {
            ForEach(Array(report.workspaces.enumerated()), id: \.offset) { index, row in
                if index > 0 { PhoneHairline() }
                HStack(spacing: H.gap) {
                    Text(verbatim: row.name).foregroundStyle(C.text)
                    Spacer(minLength: 0)
                    Text(row.tokens?.formatted() ?? "Not reported")
                        .monospacedDigit()
                        .foregroundStyle(C.soft)
                        .multilineTextAlignment(.trailing)
                }
                .phoneFont(H.rowSize)
                .padding(.vertical, H.gap)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, M.cardInside)
        .background(RoundedRectangle(cornerRadius: M.cardRadius).fill(C.surface))
    }

    private func limitCard(_ limit: PhoneUsageReport.Limit) -> some View {
        VStack(alignment: .leading, spacing: H.gap) {
            Text(verbatim: limit.id.title).phoneFont(H.rowSize, .semibold).foregroundStyle(C.text)
            HStack(spacing: H.gap) {
                Text(verbatim: limit.id.name.isEmpty ? "Unknown window" : UsageBoard.windowTitle(limit.id.name))
                Spacer(minLength: 0)
                if let percent = limit.percent {
                    Text("\(percent.formatted())% used").monospacedDigit()
                } else {
                    Text(limit.expired ? "Awaiting update" : "Not reported")
                }
            }
            .phoneFont(H.rowSize)
            .foregroundStyle(C.body)
            if let percent = limit.percent {
                ProgressView(value: min(percent, 100), total: 100).tint(C.accent).accessibilityHidden(true)
            }
            if let date = limit.reset {
                let time = date.formatted(date: .abbreviated, time: .shortened)
                Text(limit.expired ? "Reset \(time)" : "Resets \(time)").phoneFont(H.detailSize).foregroundStyle(C.soft)
            }
        }
        .padding(M.cardInside)
        .background(RoundedRectangle(cornerRadius: M.cardRadius).fill(C.surface))
        .accessibilityElement(children: .combine)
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
