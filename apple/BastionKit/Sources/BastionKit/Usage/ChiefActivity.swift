import Foundation

/// One Mac's reported Chief turns ending today, across all of its threads.
public struct ChiefActivity: Equatable, Sendable {
    public let summary: String
    let hostID: String
    let generation: Int
    let workspaceID: String
    let createdMs: UInt64
    let fromMs: UInt64
    let toMs: UInt64
    private let day: DateInterval
    private let zone: String
    private let reference: Date

    public static func read(
        on connection: Connection, workspaceID: String, createdMs: UInt64, generation: Int,
        expectedHostID: String, now: Date, calendar: Calendar
    ) async throws -> ChiefActivity {
        try Task.checkCancellation()
        let zone = calendar.timeZone.identifier
        guard ChatToolAccess.validID(expectedHostID), createdMs > 0, now < .distantFuture,
              let end = UInt64(exactly: (now.timeIntervalSince1970 * 1_000).rounded(.down)),
              let day = calendar.dateInterval(of: .day, for: now),
              let start = UInt64(exactly: (day.start.timeIntervalSince1970 * 1_000).rounded()),
              WorkspaceTurnReport.valid(workspaceID, fromMs: max(start, createdMs), toMs: end) else {
            throw CommandError(code: .invalidArgument, message: "Chief’s workspace or activity period is invalid.")
        }
        let report = try await connection.workspaceTurns(
            workspaceID: workspaceID, fromMs: max(start, createdMs), toMs: end,
            generation: generation, expectedHostID: expectedHostID)
        try Task.checkCancellation()
        // A turn may cross midnight, but it cannot predate this workspace.
        guard report.records.allSatisfy({ row in
            row.endMs >= createdMs && (row.durationMs ?? 0) <= row.endMs - createdMs
        }) else {
            throw CommandError(code: .failedPrecondition, message: "Chief’s activity predates this workspace.")
        }
        return ChiefActivity(summary: describe(report.total), hostID: report.hostID, generation: generation,
                             workspaceID: report.workspaceID, createdMs: createdMs,
                             fromMs: report.fromMs, toMs: report.toMs, day: day, zone: zone, reference: now)
    }

    public func isCurrent(now: Date, calendar: Calendar) -> Bool {
        now >= reference && now < day.end && calendar.timeZone.identifier == zone
            && calendar.dateInterval(of: .day, for: now) == day
    }

    private static func describe(_ totals: WorkspaceTurnReport.Figures) -> String {
        guard totals.turns > 0 else { return "No turns reported today." }
        let turns = totals.turns == 1 ? "1 recorded turn" : "\(totals.turns) recorded turns"
        let time = LoadedToolCall.formatted(totals.durationMs).map {
            $0 + (totals.durationPartial ? " (partial)" : "")
        } ?? "not reported"
        let cost = totals.costUSD.map {
            "Reported cost \(WorkspaceSpend.dollars($0))" + (totals.costPartial ? " (partial)" : "")
        } ?? "Cost not reported"
        return "\(turns) · Agent time \(time) · \(cost)"
    }
}
