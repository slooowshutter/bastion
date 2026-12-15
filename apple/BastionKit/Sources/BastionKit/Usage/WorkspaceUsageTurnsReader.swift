import SwiftUI

struct WorkspaceUsageTask: Identifiable, Equatable {
    let request: AgentTurnReport.Request
    let title: String
    let running: Bool
    private var observedMs: UInt64?
    var resultSequence: UInt64?
    var id: String { request.chatID }
    var elapsed: String? { observedMs.map(ChatRows.duration) }

    func advances(visible: Bool, phase: ScenePhase) -> Bool {
        visible && phase != .background && observedMs != nil
    }

    func elapsed(after interval: Duration) -> String? {
        guard let observedMs, interval >= .zero,
              let delta = UInt64(exactly: (interval / .milliseconds(1)).rounded(.down)) else { return nil }
        let (total, overflow) = observedMs.addingReportingOverflow(delta)
        return overflow ? nil : ChatRows.duration(total)
    }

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
            if row.running, !chat.hasRetry, let hostNow, chat.runningTurnStart(hostNow: hostNow) != nil,
               let now = UInt64(exactly: (hostNow.timeIntervalSince1970 * 1000).rounded(.down)), now >= chat.turnStartedMs {
                row.observedMs = now - chat.turnStartedMs
            }
            // A past turn must not stand in for the answer to work still in progress.
            if chat.state == .idle || chat.state == .exited,
               chat.pendingApprovals == 0, !chat.hasRetry, !chat.hasTurnStartedMs, chat.queued == 0, chat.lastSeq > 0 {
                row.resultSequence = chat.lastSeq
            }
            return row
        }
        .sorted { ($0.request.createdMs, $0.id) < ($1.request.createdMs, $1.id) }
    }
}

struct WorkspaceUsageResult {
    let title: String
    let text: String
    let recordedMs: UInt64

    @MainActor init(_ preview: AgentTurnPreview) {
        title = preview.failure == nil ? "Result" : "Error"
        text = RecordedTurnReader.text(preview.failure ?? preview.response)
        recordedMs = preview.request.turn.endMs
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
        case result(WorkspaceUsageResult)
        case missing(String)
        case unavailable(String)
    }

    struct Selection {
        let id = UUID()
        let scope: Scope
        let request: AgentTurnReport.Request
        let resultSequence: UInt64?
        var phase = Phase.reading

        func matches(_ row: WorkspaceUsageTask) -> Bool {
            request == row.request && (resultSequence == nil || resultSequence == row.resultSequence)
        }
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
        start(request, in: scope, current: current, read: read)
    }

    private typealias Preview = @MainActor (AgentTurnCalls.Request) async throws -> AgentTurnPreview

    func openResult(_ row: WorkspaceUsageTask, in scope: Scope,
                    current: @escaping @MainActor (AgentTurnReport.Request) -> Bool,
                    read: @escaping @MainActor (AgentTurnReport.Request) async throws -> AgentTurnReport,
                    preview: @escaping @MainActor (AgentTurnCalls.Request) async throws -> AgentTurnPreview) {
        guard let sequence = row.resultSequence else { return }
        start(row.request, in: scope, current: current, read: read, result: (sequence, preview))
    }

    private func start(_ request: AgentTurnReport.Request, in scope: Scope,
                       current: @escaping @MainActor (AgentTurnReport.Request) -> Bool,
                       read: @escaping @MainActor (AgentTurnReport.Request) async throws -> AgentTurnReport,
                       result: (sequence: UInt64, preview: Preview)? = nil) {
        guard request.workspaceID == scope.workspace, request.fromMs == max(scope.interval.lowerBound, request.createdMs),
              request.toMs == scope.interval.upperBound, current(request) else { return }
        if let selection, selection.scope == scope, selection.request == request,
           selection.resultSequence == result?.sequence, task != nil { return }
        close()
        let shown = Selection(scope: scope, request: request, resultSequence: result?.sequence)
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
            self.selection?.phase = phase
            if let result, case .ready(let report) = phase {
                let latest = await self.latest(in: report, id: shown.id, current: current, preview: result.preview)
                guard !Task.isCancelled, self.selection?.id == shown.id else { return }
                guard current(request) else { self.close(); return }
                self.selection?.phase = latest
            }
            self.task = nil
        }
    }

    private func latest(in report: AgentTurnReport, id: UUID,
                        current: @MainActor (AgentTurnReport.Request) -> Bool, preview: Preview) async -> Phase {
        // The report is newest first. The ID order within a tie says nothing about which came last.
        guard let turn = report.turns.first else { return .missing("No recorded turns in this period.") }
        guard report.turns.dropFirst().first?.endMs != turn.endMs else {
            return .missing("Several turns share the latest time. Choose one in Recorded turns.")
        }
        guard turn.outcome == .completed || turn.outcome == .failed,
              let item = AgentTurnCalls.Request(turn: turn, in: report), AgentTurnPreview.target(item) != nil else {
            return .missing("The latest turn has no verified result. Check Recorded turns.")
        }
        do {
            let value = try await inspect(item, in: id, current: current, read: preview)
            guard value.request == item else { return .unavailable("This reply belongs to a different turn.") }
            return .result(WorkspaceUsageResult(value))
        } catch {
            return .unavailable("Couldn’t verify this result on the Mac.")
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
        // Each caller also verifies the returned request.
        return value
    }
}
