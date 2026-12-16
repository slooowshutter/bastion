import BastionKit
import SwiftUI

struct PhoneAgentTurnsSource {
    struct Request: Equatable {
        let id = UUID()
        let agent: PhoneAgentFamily.ID
        let machine: PhoneMachineLink.ID
        let zone: TimeZone
        let start: UInt64
        let query: AgentTurnReport.Request
    }

    let agent: PhoneAgentFamily.ID
    let machine: PhoneMachineLink.ID
    let current: @MainActor () -> (BNChat, Date)?
    let query: @Sendable (AgentTurnReport.Request) async throws -> AgentTurnReport
    var callQuery: (@Sendable (AgentTurnCalls.Request) async throws -> AgentTurnCalls)?
    var previewQuery: (@Sendable (AgentTurnCalls.Request) async throws -> AgentTurnPreview)?
    var recentQuery: (@Sendable (BNChat) async throws -> RecentToolHistory)?
    var replyQuery: (@Sendable (BNChat) async throws -> String?)?
    var turnQuery: (@Sendable (BNChat) async throws -> RecentTurnHistory)?
    var turnClock: @MainActor () -> PhoneModel.HostClock? = { nil }
    var historyHeld: @MainActor () -> Bool = { false }

    @MainActor func request(in zone: TimeZone) -> Request? {
        guard let (chat, now) = current(), now.timeIntervalSince1970 > 0, now < .distantFuture else { return nil }
        let range = PhoneUsageRange(.today, now: now, timeZone: zone)
        guard let query = AgentTurnReport.Request(chat: chat, fromMs: range.tokensFromMs, toMs: range.toMs),
              query.chatID == agent.target.id.chatID, query.workspaceID == agent.target.id.workspaceID,
              query.createdMs == agent.target.chat.created else { return nil }
        return Request(agent: agent, machine: machine, zone: zone, start: range.tokensFromMs, query: query)
    }

    @MainActor func valid(_ request: Request, in zone: TimeZone) -> Bool {
        guard request.agent == agent, request.machine == machine, request.zone == zone,
              let (chat, now) = current(), now.timeIntervalSince1970 > 0, now < .distantFuture else { return false }
        let range = PhoneUsageRange(.today, now: now, timeZone: zone)
        // Keep the tap's upper bound. Only a deliberate refresh moves it forward.
        return request.start == range.tokensFromMs && request.query.toMs <= range.toMs
            && request.query == AgentTurnReport.Request(chat: chat, fromMs: range.tokensFromMs, toMs: request.query.toMs)
    }

    @MainActor func read(_ request: Request) async -> Result<AgentTurnReport, PhoneCreateError>? {
        guard !Task.isCancelled, valid(request, in: request.zone) else { return nil }
        let result: Result<AgentTurnReport, PhoneCreateError>
        do {
            let report = try await query(request.query)
            guard report.request == request.query, report.hostID == machine.source.hostID else { return nil }
            result = .success(report)
        } catch {
            // Refusals can contain private text. Show only the kind of failure.
            let message: String
            if let error = error as? CommandError {
                message = error.code == .invalidArgument ? "Update this Mac to see recorded turns."
                    : "This Mac couldn’t provide a complete turn report."
            } else {
                message = "Couldn’t load recorded turns. Check the connection to this Mac."
            }
            result = .failure(.init(message: message))
        }
        guard !Task.isCancelled, valid(request, in: request.zone) else { return nil }
        return result
    }

    @MainActor func readCalls(_ item: AgentTurnCalls.Request, in report: AgentTurnReport, visit: Request,
                              visible: @MainActor () -> Bool) async throws -> AgentTurnCalls {
        try await detail(item, in: report, visit: visit, visible: visible, query: callQuery, target: \.request)
    }

    @MainActor func readPreview(_ item: AgentTurnCalls.Request, in report: AgentTurnReport, visit: Request,
                                visible: @MainActor () -> Bool) async throws -> AgentTurnPreview {
        guard item.turn.outcome != .unknown else { throw CancellationError() }
        return try await detail(item, in: report, visit: visit, visible: visible, query: previewQuery, target: \.request)
    }

    /// The chart owns the selected turn. This screen owns the visit to that
    /// report, including refreshes that happen to return identical data.
    @MainActor private func detail<Value: Sendable>(
        _ item: AgentTurnCalls.Request, in report: AgentTurnReport, visit: Request, visible: @MainActor () -> Bool,
        query: (@Sendable (AgentTurnCalls.Request) async throws -> Value)?, target: KeyPath<Value, AgentTurnCalls.Request>
    ) async throws -> Value {
        func currentVisit() -> Bool {
            !Task.isCancelled && visible() && valid(visit, in: visit.zone)
        }
        guard let query, currentVisit(), report.request == visit.query,
              report.hostID.utf8.elementsEqual(machine.source.hostID.utf8),
              AgentTurnCalls.Request(turn: item.turn, in: report) == item else { throw CancellationError() }
        let response: Value
        do {
            response = try await query(item)
        } catch {
            guard currentVisit() else { throw CancellationError() }
            throw error
        }
        guard currentVisit(), response[keyPath: target] == item else { throw CancellationError() }
        return response
    }
}

struct PhoneAgentTurns: View {
    let source: PhoneAgentTurnsSource
    @Environment(\.timeZone) private var zone
    @Environment(\.scenePhase) private var phase
    @State private var asked: PhoneAgentTurnsSource.Request?
    @State private var response: Result<AgentTurnReport, PhoneCreateError>?

    var body: some View {
        let expanded = asked != nil || response != nil
        let valid = asked.map { source.valid($0, in: zone) } ?? true
        VStack(alignment: .leading, spacing: PhoneTheme.Home.gap) {
            Button {
                if expanded { close() } else { load() }
            } label: {
                HStack {
                    Text("Recorded turns")
                    Spacer()
                    Text("Today").foregroundStyle(.secondary)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                }
                .frame(minHeight: PhoneTheme.Metric.tap)
                .contentShape(Rectangle())
            }
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("inspect.turns")
            if valid {
                switch response {
                case .success(let report):
                    if let visit = asked, source.callQuery != nil {
                        chart(report, visit: visit).id(visit.id)
                    } else {
                        AgentTurnChart(report: report)
                    }
                    Button("Refresh", action: load)
                        .accessibilityIdentifier("inspect.turns.refresh")
                case .failure(let problem):
                    Text(verbatim: problem.message).foregroundStyle(.secondary)
                        .accessibilityIdentifier("inspect.turns.error")
                    Button("Try again", action: load)
                        .accessibilityIdentifier("inspect.turns.retry")
                case nil:
                    if asked != nil {
                        ProgressView("Reading recorded turns…").accessibilityIdentifier("inspect.turns.loading")
                    }
                }
            }
        }
        .buttonStyle(.borderless)
        .onChange(of: valid) { _, ok in if !ok { close() } }
        .onChange(of: phase) { _, next in if next != .active { close() } }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            if let asked, !source.valid(asked, in: zone) { close() }
        }
        .onDisappear { close() }
        .task(id: asked?.id) {
            guard let request = asked, phase == .active, response == nil else { return }
            let result = await source.read(request)
            guard !Task.isCancelled, request == asked else { return }
            guard let result, source.valid(request, in: zone) else {
                close()
                return
            }
            response = result
        }
    }

    private func load() {
        guard phase == .active else { return }
        close()
        asked = source.request(in: zone)
        if asked == nil {
            response = .failure(.init(message: "Recorded turns are unavailable for this chat."))
        }
    }

    private func chart(_ report: AgentTurnReport, visit: PhoneAgentTurnsSource.Request) -> AgentTurnChart {
        let visible: @MainActor () -> Bool = {
            phase == .active && asked == visit && zone == visit.zone && response == .success(report)
        }
        let calls: @MainActor (AgentTurnCalls.Request) async throws -> AgentTurnCalls = { item in
            try await source.readCalls(item, in: report, visit: visit, visible: visible)
        }
        guard source.previewQuery != nil else { return AgentTurnChart(report: report, readCalls: calls) }
        return AgentTurnChart(report: report, readCalls: calls, readPreview: { item in
            try await source.readPreview(item, in: report, visit: visit, visible: visible)
        })
    }

    private func close() {
        asked = nil
        response = nil
    }
}
