import SwiftUI

/// One expanded workspace. The caller supplies the current verified chats and
/// checks the live connection, page, workspace and chat at each read boundary.
public struct WorkspaceUsageTurns<Visit: Equatable>: View {
    private typealias Reader = WorkspaceUsageTurnsReader<Visit>
    private let scope: Reader.Scope
    private let rows: [WorkspaceUsageTask]
    private let current: @MainActor (AgentTurnReport.Request) -> Bool
    private let readTurns: @MainActor (AgentTurnReport.Request) async throws -> AgentTurnReport
    private let readCalls: @MainActor (AgentTurnCalls.Request) async throws -> AgentTurnCalls
    private let readPreview: @MainActor (AgentTurnCalls.Request) async throws -> AgentTurnPreview
    @StateObject private var reader = Reader()

    /// Change visit when the verified host, project or workspace incarnation,
    /// connection generation or report changes. Supply every chat on this Mac.
    public init?(
        visit: Visit, hostID: String, workspaceID: String, interval: Range<UInt64>,
        chats: [BNChat], running: Set<String> = [], hostNow: Date? = nil,
        current: @escaping @MainActor (AgentTurnReport.Request) -> Bool,
        readTurns: @escaping @MainActor (AgentTurnReport.Request) async throws -> AgentTurnReport,
        readCalls: @escaping @MainActor (AgentTurnCalls.Request) async throws -> AgentTurnCalls,
        readPreview: @escaping @MainActor (AgentTurnCalls.Request) async throws -> AgentTurnPreview
    ) {
        guard ChatToolAccess.validID(hostID) else { return nil }
        let rows = WorkspaceUsageTask.rows(workspaceID: workspaceID, interval: interval, chats: chats, running: running, hostNow: hostNow)
        guard !rows.isEmpty else { return nil }
        self.rows = rows
        scope = Reader.Scope(visit: visit, host: Data(hostID.utf8), interval: interval, workspace: workspaceID)
        self.current = current
        self.readTurns = readTurns
        self.readCalls = readCalls
        self.readPreview = readPreview
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Current chats").font(.subheadline.weight(.semibold))
            Text("Each chat shows its own recorded turns for this period.")
                .foregroundStyle(.secondary)
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: "Task · \(row.title)").fontWeight(.medium)
                    if row.running {
                        let time = row.elapsed.map { " · \($0) since turn start, including waits" } ?? ""
                        Text(verbatim: "Still running now" + time).foregroundStyle(.secondary)
                            .accessibilityIdentifier("usage.turns.running." + row.id)
                    }
                    if let shown = reader.selection, shown.scope == scope, shown.request == row.request {
                        Button("Hide recorded turns") { reader.close() }
                            .accessibilityLabel(Text(verbatim: "Hide recorded turns for \(row.title)"))
                            .accessibilityIdentifier("usage.turns.hide")
                        details(shown)
                    } else {
                        Button("Recorded turns") { open(row) }
                            .accessibilityLabel(Text(verbatim: "Recorded turns for \(row.title)"))
                            .accessibilityIdentifier("usage.turns.read." + row.id)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .contain)
            }
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
        .privacySensitive()
        .onChange(of: scope) { reader.close() }
        .onChange(of: rows.map(\.request)) { _, requests in
            if let shown = reader.selection, !requests.contains(shown.request) { reader.close() }
        }
        .onDisappear { reader.close() }
        .onKeyPress(.escape) {
            guard reader.selection != nil else { return .ignored }
            reader.close()
            return .handled
        }
    }

    private func open(_ row: WorkspaceUsageTask) {
        reader.open(row.request, in: scope, current: current, read: readTurns)
    }

    @ViewBuilder private func details(_ shown: Reader.Selection) -> some View {
        switch shown.phase {
        case .reading:
            Text("Reading recorded turns…")
        case .unavailable(let reason):
            Text(verbatim: reason)
                .accessibilityIdentifier("usage.turns.error")
            Button("Try again") {
                reader.open(shown.request, in: scope, current: current, read: readTurns)
            }
            .accessibilityIdentifier("usage.turns.retry")
        case .ready(let report):
            AgentTurnChart(report: report, readCalls: { item in
                try await reader.inspect(item, in: shown.id, current: current, read: readCalls)
            }, readPreview: { item in
                try await reader.inspect(item, in: shown.id, current: current, read: readPreview)
            })
            .id(shown.id)
        }
    }
}
