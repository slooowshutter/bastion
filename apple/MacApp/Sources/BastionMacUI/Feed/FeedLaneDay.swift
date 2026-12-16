import BastionKit
import SwiftUI

@MainActor enum FeedLaneDay {
    static func choices(_ days: [WorkspaceFeed.Day], now: Date, calendar: Calendar) -> [(title: String, date: Date)] {
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now).map { calendar.startOfDay(for: $0) }
        var choices: [(String, Date)] = []
        if let yesterday, days.contains(where: { $0.id == yesterday }) { choices.append(("Yesterday", yesterday)) }
        if days.contains(where: { $0.id == today }) { choices.append(("Today", today)) }
        return choices
    }

    static func start(_ event: WorkspaceFeed.Event) -> UInt64? {
        guard event.pending, event.filter == .agents, let request = event.request,
              event.ms == request.since, event.ms >= DashboardState.knownFrom,
              let agent = event.agent, agent.status == .needsYou, agent.id == event.chatID,
              request.target.shown == AgentsLink.shown(agent), request.since >= request.target.chatCreated,
              request.since >= request.target.workspaceCreated else { return nil }
        return request.since
    }

    /// Current requests all end at the same instant. The longest clipped
    /// span is their union, even if they started on different days.
    struct Waits {
        private var spans = [String: (shown: ShownChat, span: Range<UInt64>)]()

        var duration: UInt64? {
            spans.values.map { $0.span.upperBound - $0.span.lowerBound }.max()
        }

        @MainActor init(on date: Date?, in days: [WorkspaceFeed.Day], now: Date, calendar: Calendar, filter: WorkspaceFeed.Filter) {
            guard filter == .all || filter == .agents, let date,
                  let interval = calendar.dateInterval(of: .day, for: date) else { return }
            let start = WorkspaceStages.ms(interval.start)
            let end = WorkspaceStages.ms(min(now, interval.end))
            guard start < end else { return }
            for day in days where day.id != nil {
                for event in day.events where event.pending && event.filter == .agents {
                    guard let since = FeedLaneDay.start(event), since < end, let id = event.chatID,
                          let target = event.request?.target, target.shown.chatID.utf8.elementsEqual(id.utf8) else { continue }
                    let clipped = max(start, since)
                    let first = min(spans[id]?.span.lowerBound ?? clipped, clipped)
                    spans[id] = (target.shown, first..<end)
                }
            }
        }

        /// A wait from a previous day can continue on a visible chat lane.
        /// Never add a row, mark or answer link for it on the new day.
        @MainActor func visible(in lanes: [WorkspaceFeed.Lane]) -> [String: Range<UInt64>] {
            var bars = [String: Range<UInt64>]()
            for lane in lanes {
                guard let id = lane.id, let wait = spans[id], wait.shown.chatID.utf8.elementsEqual(id.utf8),
                      let agent = lane.events.lazy.compactMap({ $0.agent }).first,
                      agent.status == .needsYou, AgentsLink.shown(agent) == wait.shown else { continue }
                bars[id] = wait.span
            }
            return bars
        }
    }

    static func waiting(on date: Date?, in days: [WorkspaceFeed.Day], now: Date, calendar: Calendar) -> UInt64? {
        Waits(on: date, in: days, now: now, calendar: calendar, filter: .all).duration
    }
}

extension FeedLaneDay {
    /// The start can be on an earlier day. Clip only after checking the full
    /// measured duration against that chat's unique creation event.
    static func turnSpans(
        on day: WorkspaceFeed.Day, in days: [WorkspaceFeed.Day], now: Date, calendar: Calendar
    ) -> [String: Range<UInt64>] {
        guard let date = day.id, let interval = calendar.dateInterval(of: .day, for: date),
              day.events.contains(where: { $0.turn != nil }) else { return [:] }
        let midnight = WorkspaceStages.ms(interval.start)
        let end = WorkspaceStages.ms(interval.end)
        let current = WorkspaceStages.ms(now)
        let starts = Dictionary(grouping: days.lazy.flatMap(\.events).filter { $0.id.hasPrefix("start/") }, by: \.chatID)
        var spans = [String: Range<UInt64>]()
        for event in day.events {
            guard let turn = event.turn, event.filter == .agents, !event.pending, !event.commit, event.request == nil,
                  event.id == "recorded/\(turn.id)", event.ms == turn.endMs, event.ms <= current,
                  event.ms > midnight, event.ms < end, let duration = turn.durationMs, duration > 0,
                  let chat = event.chatID, chat.utf8.elementsEqual(turn.chatID.utf8),
                  let matches = starts[chat], matches.count == 1, let start = matches.first,
                  start.id.utf8.elementsEqual(("start/" + chat).utf8), start.date != nil, start.filter == .agents,
                  !start.pending, start.turn == nil, start.ms <= event.ms, duration <= event.ms - start.ms else { continue }
            spans[event.id] = max(midnight, event.ms - duration)..<event.ms
        }
        return spans
    }
}
