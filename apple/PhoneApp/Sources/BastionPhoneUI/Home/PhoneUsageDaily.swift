import BastionKit
import SwiftUI

struct PhoneUsageDailySource: Sendable {
    struct Target: Equatable, Sendable {
        let link: PhoneMachineLink.ID
        let attempt: UUID
        let period: PhoneUsagePeriod
        let request: DailyAccountSpend.Request
    }

    let link: PhoneMachineLink.ID
    let current: @MainActor @Sendable (PhoneMachineRow?) -> (WorkState, Date)?
    let query: @Sendable (DailyAccountSpend.Request) async throws -> DailyAccountSpend

    @MainActor static func live(_ model: PhoneModel, recordID: String) -> Self? {
        let active: @MainActor @Sendable () -> PhoneMachineLink? = {
            guard let connection = model.connection(ofRecord: recordID) else { return nil }
            return PhoneMachineLink(recordID, hosts: model.hosts, connection: connection,
                                    generation: model.modelListsConnection[recordID, default: 0])
        }
        guard let machine = active(), machine.id.epoch != nil else { return nil }
        let id = machine.id
        let connection = machine.connection
        return Self(link: id, current: { row in
            guard let fresh = active(), fresh.id == id else { return nil }
            if let row, !fresh.matches(row) { return nil }
            return (fresh.host.work, model.hostNow(of: recordID))
        }, query: { request in
            try await connection.dailyAccountSpend(request, generation: id.commandGeneration, expectedHostID: id.source.hostID)
        })
    }

    @MainActor func target(
        _ base: PhoneModelSpendSource.Request, timeZone: TimeZone, on machine: PhoneMachineRow? = nil
    ) -> Target? {
        let range = base.range
        guard link.source == base.id.machine, link.epoch != nil, link.epoch == base.id.epoch,
              base.zone.identifier == timeZone.identifier, let (work, now) = current(machine), base.contains(now: now),
              range.tokensFromMs < range.toMs,
              let request = DailyAccountSpend.Request(interval: range.tokensFromMs..<range.toMs, timeZone: timeZone, work: work),
              request.offsetMinutes == range.offsetMinutes else { return nil }
        return Target(link: link, attempt: base.attempt, period: base.period, request: request)
    }
}

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home
private typealias M = PhoneTheme.Metric

struct PhoneUsageDaily: View {
    let source: PhoneUsageDailySource
    let target: PhoneUsageDailySource.Target
    let request: PhoneModelSpendSource.Request
    let selected: @MainActor () -> PhoneMachineRow?

    @Environment(\.timeZone) private var zone
    @Environment(\.scenePhase) private var phase
    @State private var attempt: UUID?
    @State private var response: Result<DailyAccountSpend, PhoneCreateError>?

    private var current: Bool {
        guard let machine = selected() else { return false }
        return source.target(request, timeZone: zone, on: machine) == target
    }

    var body: some View {
        let valid = current
        let expanded = attempt != nil
        VStack(alignment: .leading, spacing: H.gap) {
            if valid {
                Button {
                    if expanded { close() } else { load() }
                } label: {
                    HStack {
                        Text("Daily spend by account").phoneFont(H.rowSize, .medium)
                        Spacer(minLength: 0)
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    }
                    .frame(minHeight: M.tap)
                    .contentShape(Rectangle())
                }
                .foregroundStyle(C.accent)
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                .accessibilityIdentifier("usage.daily.open")
                if expanded {
                    switch response {
                    case .success(let report):
                        DailyAccountChart(report: report)
                    case .failure(let problem):
                        Text(verbatim: problem.message).phoneFont(H.detailSize).foregroundStyle(C.del)
                            .accessibilityIdentifier("usage.daily.error")
                        Button("Try again") { load() }
                            .frame(minHeight: M.tap).foregroundStyle(C.accent)
                            .accessibilityIdentifier("usage.daily.retry")
                    case nil:
                        ProgressView("Reading daily costs…").accessibilityIdentifier("usage.daily.loading")
                    }
                }
            } else {
                Text("Refresh usage to check daily costs for this Mac.")
                    .phoneFont(H.detailSize).foregroundStyle(C.soft)
                    .accessibilityIdentifier("usage.daily.stale")
            }
        }
        .padding(.horizontal, M.cardInside)
        .padding(.bottom, expanded ? M.cardInside : 0)
        .background(RoundedRectangle(cornerRadius: M.cardRadius).fill(C.surface))
        .onChange(of: valid) { _, ok in if !ok { close() } }
        .onChange(of: phase) { _, new in if new != .active { close() } }
        .onDisappear { close() }
        .task(id: attempt) {
            guard let tap = attempt, !Task.isCancelled, phase == .active, current else { return }
            let result: Result<DailyAccountSpend, PhoneCreateError>
            do {
                result = .success(try await source.query(target.request))
            } catch {
                // Refusals can contain raw account details. Only surface the kind of failure.
                let message = error is CommandError ? "The Mac couldn’t provide a complete daily cost report."
                    : "Couldn’t load daily costs. Check the connection to this Mac."
                result = .failure(PhoneCreateError(message: message))
            }
            guard !Task.isCancelled, tap == attempt, phase == .active, current else { return }
            response = result
        }
    }

    private func load() {
        guard phase == .active, current else { return }
        response = nil
        attempt = UUID()
    }

    private func close() {
        attempt = nil
        response = nil
    }
}
