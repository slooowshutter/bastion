import SwiftUI

struct WorkspaceUsageTask: Identifiable {
    let request: AgentTurnReport.Request
    let title: String
    let running: Bool
    var elapsed: String?
    var id: String { request.chatID }

    static func rows(
        workspaceID: String, interval: Range<UInt64>, chats: [BNChat], running: Set<String>, hostNow: Date? = nil
    ) -> [Self] {
        guard WorkspaceTurnReport.valid(workspaceID, fromMs: interval.lowerBound, toMs: interval.upperBound) else { return [] }
        // Check for duplicates before filtering. Another workspace may claim the same chat.
        let grouped = Dictionary(grouping: chats, by: \.chatID)
        return chats.compactMap { chat -> Self? in
            guard chat.workspaceID.utf8.elementsEqual(workspaceID.utf8), grouped[chat.chatID]?.count == 1,
                  let request = AgentTurnReport.Request(chat: chat, fromMs: interval.lowerBound, toMs: interval.upperBound)
            else { return nil }
            let title = chat.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = !title.isEmpty && title.utf8.count <= Limits.titleMaxBytes &&
                !title.unicodeScalars.contains { $0.properties.isBidiControl || $0.properties.generalCategory == .control }
                ? ToolCallText.safe(title) : "Untitled chat"
            var row = Self(request: request, title: label, running: chat.state == .running && running.contains(chat.chatID))
            if row.running, let hostNow, chat.runningTurnStart(hostNow: hostNow) != nil,
               let now = UInt64(exactly: (hostNow.timeIntervalSince1970 * 1000).rounded(.down)), now >= chat.turnStartedMs {
                row.elapsed = ChatRows.duration(now - chat.turnStartedMs)
            }
            return row
        }
        .sorted { ($0.request.createdMs, $0.id) < ($1.request.createdMs, $1.id) }
    }
}

@MainActor
final class WorkspaceUsageTurnsReader<Visit: Equatable>: ObservableObject {
    struct Scope: Equatable {
        let visit: Visit
        let host: Data
        let interval: Range<UInt64>
        let workspace: String
    }

    enum Phase {
        case reading
        case ready(AgentTurnReport)
        case unavailable(String)
    }

    struct Selection {
        let id = UUID()
        let scope: Scope
        let request: AgentTurnReport.Request
        var phase = Phase.reading
    }

    @Published private(set) var selection: Selection?
    private(set) var task: Task<Void, Never>?

    func close() {
        task?.cancel()
        task = nil
        selection = nil
    }

    func open(_ request: AgentTurnReport.Request, in scope: Scope,
              current: @escaping @MainActor (AgentTurnReport.Request) -> Bool,
              read: @escaping @MainActor (AgentTurnReport.Request) async throws -> AgentTurnReport) {
        guard request.workspaceID == scope.workspace, request.fromMs == max(scope.interval.lowerBound, request.createdMs),
              request.toMs == scope.interval.upperBound, current(request) else { return }
        if let selection, selection.scope == scope, selection.request == request, case .reading = selection.phase { return }
        close()
        let shown = Selection(scope: scope, request: request)
        selection = shown
        task = Task { [weak self] in
            guard !Task.isCancelled, self?.selection?.id == shown.id else { return }
            guard current(request) else { self?.close(); return }
            let phase: Phase
            do {
                let report = try await read(request)
                phase = report.request == request && report.hostID.utf8.elementsEqual(scope.host)
                    ? .ready(report) : .unavailable("This report belongs to a different Mac, chat or period.")
            } catch {
                phase = .unavailable(Self.failure(error))
            }
            guard !Task.isCancelled, let self, self.selection?.id == shown.id else { return }
            guard current(request) else { self.close(); return }
            self.task = nil
            self.selection?.phase = phase
        }
    }

    // Command messages can contain chat text. Only explain the verified error class.
    static func failure(_ error: Error) -> String {
        if error is CancellationError { return "Reading recorded turns was cancelled." }
        if error is ConnectionError { return "The connection to the Mac changed or is unavailable." }
        switch (error as? CommandError)?.code {
        case .invalidArgument: return "The Mac rejected this period or the requested usage details."
        case .failedPrecondition: return "The Mac couldn’t verify a complete report for this chat."
        case .notFound: return "This chat is no longer available on the Mac."
        case .limitExceeded: return "The report exceeded the Mac’s usage limit."
        case .staleEpoch, .shuttingDown, .pingTimeout: return "The connection to the Mac changed or is unavailable."
        default: return "The Mac couldn’t provide the recorded turns."
        }
    }

    func inspect<Value: Sendable>(_ item: AgentTurnCalls.Request, in id: UUID,
                                  current: @MainActor (AgentTurnReport.Request) -> Bool,
                                  read: @MainActor (AgentTurnCalls.Request) async throws -> Value) async throws -> Value {
        func check() throws {
            try Task.checkCancellation()
            guard let selection, selection.id == id, case .ready(let report) = selection.phase,
                  AgentTurnCalls.Request(turn: item.turn, in: report) == item else { throw ConnectionError.stopped }
            guard current(item.request) else {
                close()
                throw ConnectionError.stopped
            }
        }
        try check()
        let value: Value
        do {
            value = try await read(item)
        } catch {
            try check()
            throw error
        }
        try check()
        // Both readers in AgentTurnChart also verify the returned request.
        return value
    }
}
