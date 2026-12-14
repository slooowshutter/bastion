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

    /// The Feed only holds current requests. Every known wait ends at
    /// the same instant, so their union begins at the earliest start.
    static func waiting(on date: Date?, in days: [WorkspaceFeed.Day], now: Date, calendar: Calendar) -> UInt64? {
        guard let date, let interval = calendar.dateInterval(of: .day, for: date) else { return nil }
        let end = WorkspaceStages.ms(min(now, interval.end))
        var earliest = end
        for day in days where day.id != nil {
            for event in day.events where event.pending && event.filter == .agents {
                if let since = Self.start(event) { earliest = min(earliest, since) }
            }
        }
        let start = max(WorkspaceStages.ms(interval.start), earliest)
        return start < end ? end - start : nil
    }
}
