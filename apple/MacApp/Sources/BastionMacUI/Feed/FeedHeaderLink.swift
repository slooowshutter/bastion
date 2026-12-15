import Foundation

enum FeedDayLink: String {
    case today = "feed:feed-day-today"
    case yesterday = "feed:feed-day-yesterday"

    var title: String { self == .today ? "Today" : "Yesterday" }

    struct Heading: Equatable {
        let day: FeedDayLink
        let date: Date
        let calendar: Calendar
        let layout: WorkspaceFeed.Layout
        let filter: WorkspaceFeed.Filter
        let dates: [Date?]
    }

    struct Anchor: Hashable {
        let date: Date?
    }

    func heading(in feed: WorkspaceFeed, layout: WorkspaceFeed.Layout, filter: WorkspaceFeed.Filter,
                 now: Date = .now, calendar: Calendar = .current) -> Heading? {
        // By chat repeats a date per chat. Lanes has a day picker instead of headings.
        guard layout != .byChat, layout != .lanes,
              let requested = calendar.date(byAdding: .day, value: self == .today ? 0 : -1, to: now)
        else { return nil }
        let date = calendar.startOfDay(for: requested)
        let dates = feed.readingDays(filter, layout: layout, calendar: calendar).map(\.id)
        guard dates.contains(date) else { return nil }
        return Heading(day: self, date: date, calendar: calendar, layout: layout, filter: filter, dates: dates)
    }
}
