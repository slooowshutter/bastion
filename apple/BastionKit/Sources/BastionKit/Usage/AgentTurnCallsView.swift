import SwiftUI

@MainActor
final class AgentTurnInspection: ObservableObject {
    enum Phase {
        case closed
        case reading
        case ready([AgentTurnCalls.Call])
        case unavailable(String)
    }

    private var request: AgentTurnCalls.Request?
    private var ticket: UUID?
    private(set) var task: Task<Void, Never>?
    @Published private var state = Phase.closed
    @Published private(set) var index = 0

    func phase(for current: AgentTurnCalls.Request) -> Phase {
        current == request ? state : .closed
    }

    func close() {
        task?.cancel()
        task = nil
        ticket = nil
        request = nil
        state = .closed
        index = 0
    }

    func open(_ request: AgentTurnCalls.Request, read: @escaping @MainActor (AgentTurnCalls.Request) async throws -> AgentTurnCalls) {
        guard ticket == nil else { return }
        let id = UUID()
        ticket = id
        self.request = request
        state = .reading
        task = Task { [weak self] in
            guard !Task.isCancelled, self?.ticket == id else { return }
            do {
                let report = try await read(request)
                guard !Task.isCancelled, let self, self.ticket == id else { return }
                guard report.request == request else {
                    self.state = .unavailable("This turn is no longer available.")
                    return
                }
                self.state = .ready(report.calls)
            } catch {
                guard !Task.isCancelled, let self, self.ticket == id else { return }
                self.state = .unavailable((error as? CommandError)?.code == .invalidArgument
                    ? "Update this Mac to see recorded tool calls."
                    : "Couldn’t load the calls for this turn.")
            }
        }
    }

    func move(_ step: Int) {
        guard case .ready(let calls) = state else { return }
        let (next, overflow) = index.addingReportingOverflow(step)
        if !overflow, calls.indices.contains(next) { index = next }
    }

    static func detail(_ call: AgentTurnCalls.Call, in zone: TimeZone) -> String {
        let outcome = switch call.outcome {
        case .completed: "Completed"
        case .failed: "Failed"
        case .declined: "Declined"
        case .cancelled: "Cancelled"
        case .unknown: "Outcome unknown"
        }
        let answer = switch call.approval {
        case .allowOnce: "Allowed once"
        case .deny: "Denied"
        case .expired: "Approval expired"
        case .cancelled: "Approval cancelled"
        case .unknown: "Approval unknown"
        case nil: ""
        }
        let date = AgentTurnChartState.stamp(call.endMs, zone: zone, dateOnly: true)
        let clock = AgentTurnChartState.stamp(call.endMs, zone: zone)
        let summary = [call.name, outcome, answer].filter { !$0.isEmpty }.joined(separator: " · ")
        return "\(summary)\nEnded \(date) at \(clock) · \(AgentTurnChartState.duration(call.durationMs))"
    }
}

struct AgentTurnCallsView: View {
    let request: AgentTurnCalls.Request
    let read: @MainActor (AgentTurnCalls.Request) async throws -> AgentTurnCalls
    @StateObject private var inspection = AgentTurnInspection()
    @Environment(\.timeZone) private var zone

    var body: some View {
        let phase = inspection.phase(for: request)
        VStack(alignment: .leading, spacing: 6) {
            let closed = if case .closed = phase { true } else { false }
            Button(closed ? "Show tool calls" : "Hide tool calls") {
                if closed { inspection.open(request, read: read) } else { inspection.close() }
            }
            .accessibilityIdentifier("agent.turns.calls")
            switch phase {
            case .closed: EmptyView()
            case .reading: Text("Reading tool calls…")
            case .unavailable(let reason):
                Text(verbatim: reason)
                    .accessibilityIdentifier("agent.turns.calls.unavailable")
            case .ready(let calls):
                if calls.indices.contains(inspection.index) {
                    navigation(calls.count)
                    Text(verbatim: AgentTurnInspection.detail(calls[inspection.index], in: zone))
                        .monospacedDigit()
                        .accessibilityIdentifier("agent.turns.calls.detail")
                    Text("Ended calls recorded in this period, newest first.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("No ended tool calls recorded for this turn in this period.")
                        .accessibilityIdentifier("agent.turns.calls.empty")
                }
            }
        }
        .onChange(of: request) { inspection.close() }
        .onDisappear { inspection.close() }
    }

    private func navigation(_ count: Int) -> some View {
        HStack {
            if count > 1 {
                Button { inspection.move(-1) } label: { Image(systemName: "chevron.left").padding(8) }
                    .accessibilityLabel("Newer tool call")
                    .accessibilityIdentifier("agent.turns.calls.newer")
                    .disabled(inspection.index == 0)
                Spacer(minLength: 0)
            }
            Text(verbatim: "Call \(inspection.index + 1) of \(count)").monospacedDigit().fontWeight(.medium)
            if count > 1 {
                Spacer(minLength: 0)
                Button { inspection.move(1) } label: { Image(systemName: "chevron.right").padding(8) }
                    .accessibilityLabel("Older tool call")
                    .accessibilityIdentifier("agent.turns.calls.older")
                    .disabled(inspection.index == count - 1)
            }
        }
    }
}
