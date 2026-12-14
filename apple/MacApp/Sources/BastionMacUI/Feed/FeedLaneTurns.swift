import SwiftUI

@MainActor extension WorkspaceFeed.Event {
    func laneClock(_ calendar: Calendar) -> String {
        let style = Date.FormatStyle(date: .omitted, time: .shortened, calendar: calendar, timeZone: calendar.timeZone)
        return date?.formatted(style) ?? "Time unknown"
    }

    func laneDetail(_ calendar: Calendar) -> String {
        guard let turn, date != nil else { return detail }
        return (["Recorded turn"] + FeedTurnDetail.details(turn, calendar: calendar)).joined(separator: " · ")
    }

    func laneHelp(_ calendar: Calendar) -> String {
        if turn != nil, date != nil { return title + " · " + laneDetail(calendar) }
        return [title, detail, laneClock(calendar)].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Keep the pointer over the same mark while its details appear.
struct FeedLaneTurnTip: View {
    let words: String
    let look: DashboardLook

    var body: some View {
        Text(verbatim: words)
            .font(look.ui(11)).monospacedDigit().foregroundStyle(look.strong)
            .fixedSize(horizontal: false, vertical: true)
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(look.card)
            .overlay(Rectangle().strokeBorder(look.hairlineStrong))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
