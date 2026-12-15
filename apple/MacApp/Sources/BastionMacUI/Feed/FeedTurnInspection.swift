import BastionKit
import SwiftUI

/// The measurements belong to a report. A prompt or tool call also belongs to one open disclosure.
struct FeedTurnInspection: View {
    struct Source {
        struct ID: Hashable {
            let report: UUID
            let feed: UUID
            let filter: UUID
            let day: Date
            let zone: TimeZone
            var laneDay: Date?

            func allows(_ event: WorkspaceFeed.Event, in layout: WorkspaceFeed.Layout) -> Bool {
                if layout == .lanes {
                    guard let laneDay, let date = event.date else { return false }
                    return Calendar.current.startOfDay(for: date) == laneDay
                }
                return laneDay == nil && (layout == .log || layout == .cards || layout == .byChat)
            }
        }

        let id: ID
        let figures: FeedFigures
        let display: FeedFigures.Display
        let current: @MainActor () -> Bool
    }

    private struct ID: Hashable {
        let visit: Source.ID
        let position: Int
    }

    private let event: WorkspaceFeed.Event
    private let position: Int
    private let source: Source
    private let look: DashboardLook
    @State private var reading: UUID?
    @State private var report: AgentTurnReport?
    @State private var failed = false
    @State private var visible = false

    @ViewBuilder static func row(_ event: WorkspaceFeed.Event, in source: Source, look: DashboardLook) -> some View {
        if let record = event.turn, source.display.chatAction(for: event) != nil {
            FeedTurnInspection(event: event, position: record.id, source: source, look: look)
                .id(ID(visit: source.id, position: record.id))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(reading == nil ? "Inspect turn" : "Hide turn") {
                if reading == nil {
                    if visible && source.current() { reading = UUID() }
                } else {
                    close()
                }
            }
            .controlSize(.small)
            .accessibilityLabel(Text(verbatim: "\(reading == nil ? "Inspect" : "Hide") turn, \(event.title)"))
            .accessibilityIdentifier("feed.turn.inspect.\(position)")
            if let reading {
                if let report {
                    AgentTurnChart(report: report, readCalls: { query in
                        try await detail(query, reading: reading) { link, generation, host in
                            try await link.agentTurnCalls(query, generation: generation, expectedHostID: host)
                        }
                    }, readPreview: { query in
                        try await detail(query, reading: reading) { link, generation, host in
                            try await link.agentTurnPreview(query, generation: generation, expectedHostID: host)
                        }
                    })
                    .id(reading)
                    .foregroundStyle(look.ink)
                } else if failed {
                    Text("Couldn’t verify this turn. Refresh usage to check it again.")
                        .foregroundStyle(look.amber)
                        .accessibilityIdentifier("feed.turn.unavailable.\(position)")
                } else {
                    Text("Checking recorded turn…").foregroundStyle(look.soft)
                }
            }
        }
        .font(look.ui(12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { visible = true }
        .onDisappear {
            visible = false
            close()
        }
        .task(id: reading) { [reading] in
            guard let reading else { return }
            guard current(reading) else { return }
            do {
                let value = try await source.figures.inspect(event, id: source.id, current: { current(reading) }) {
                    link, generation, host, turn in
                    try await link.recordedTurn(turn, generation: generation, expectedHostID: host)
                }
                if current(reading) { report = value }
            } catch {
                if current(reading) { failed = true }
            }
        }
    }

    private func close() {
        reading = nil
        report = nil
        failed = false
    }

    private func current(_ id: UUID) -> Bool {
        visible && !Task.isCancelled && id == reading && source.current()
    }

    private func detail<Value: Sendable>(
        _ query: AgentTurnCalls.Request, reading: UUID,
        fetch: @MainActor (Connection, Int, String) async throws -> Value
    ) async throws -> Value {
        guard let report, AgentTurnCalls.Request(turn: query.turn, in: report) == query else { throw CancellationError() }
        return try await source.figures.inspect(event, id: source.id, current: { current(reading) }) { link, generation, host, _ in
            try await fetch(link, generation, host)
        }
    }
}
