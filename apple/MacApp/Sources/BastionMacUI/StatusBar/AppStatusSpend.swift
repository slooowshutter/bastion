import BastionKit
import Foundation

struct StatusWorkspaceWeek: Equatable {
    let amount: Double
    let through: Date
    let timeZone: TimeZone

    @MainActor init?(selection: AppStatusState, hosts: [WorkHost], usage: UsageController, connection: Connection?) {
        guard let host = selection.hostID, !host.isEmpty,
              let id = selection.workspaceID, !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, id != "unknown",
              selection.machines.count(where: { $0.id == host }) == 1,
              selection.machines.first(where: { $0.id == host })?.state == .ready,
              hosts.count(where: { $0.chip.id == host }) == 1,
              let work = hosts.first(where: { $0.chip.id == host })?.work,
              !work.isChiefWorkspace(id), work.workspaces.count(where: { $0.workspaceID == id }) == 1,
              let workspace = work.workspaces.first(where: { $0.workspaceID.utf8.elementsEqual(id.utf8) }),
              workspace.state == .ready, let connection,
              let source = usage.verifiedSummary(for: host, on: connection), source.workspacesComplete else { return nil }
        let now = usage.now()
        let end = source.interval.upperBound
        guard end - source.interval.lowerBound == UsageSummary.span, end <= WorkspaceStages.ms(now),
              end >= DashboardUsage.startOfDay(now, timeZone: usage.timeZone),
              let cost = Self.price(of: id, rows: usage.summary.workspaces) else { return nil }
        amount = cost
        through = Date(timeIntervalSince1970: Double(end) / 1000)
        timeZone = usage.timeZone
    }

    static func price(of id: String, rows: [UsageRowValue]) -> Double? {
        // Check the whole report, then use the exact row. Overview groups
        // smaller workspaces together, and zero can mean no price was sent.
        guard let row = rows.first(where: { $0.keys.first?.utf8.elementsEqual(id.utf8) == true }), row.costUsd > 0,
              !rows.contains(where: { $0.keys.first?.isEmpty == true }),
              WorkspaceSpend(rows: rows, cut: false).total != nil else { return nil }
        return row.costUsd
    }
}

extension AppStatusWords {
    static func cost(_ state: AppStatusState, _ actions: AppStatusActions) -> StatusBarItem? {
        guard let week = state.week else { return nil }
        let price = WorkspaceSpend.dollars(week.amount)
        let stamp = week.through.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: week.timeZone))
        let help = "This workspace reported \(price) over the last 7 days as of \(stamp). Includes reported costs only. Open Usage."
        return StatusBarItem(.cost, text: price, detail: "reported · 7 days", tooltip: help, click: { _ in actions.openUsage() })
    }
}
