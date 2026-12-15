import SwiftUI

extension WorkspaceFeed {
    /// Keep the snapshot's newest-first order for routing, reports and lanes.
    /// The reading views show earlier events first without reversing ties.
    func readingDays(_ filter: Filter, layout: Layout, calendar: Calendar) -> [Day] {
        let sections = days(filter, calendar: calendar)
        guard layout == .timeline || layout == .log || layout == .cards else { return sections }
        var result = sections.reversed().compactMap { day -> Day? in
            guard let date = day.id else { return nil }
            return Day(id: date, events: day.events.sorted { $0.ms < $1.ms })
        }
        if let unknown = sections.last, unknown.id == nil { result.append(unknown) }
        return result
    }
}

struct FeedDayHeading: View {
    let day: WorkspaceFeed.Day
    let now: Date
    let calendar: Calendar
    let look: DashboardLook

    static func title(_ date: Date?, now: Date, calendar: Calendar) -> String {
        guard let date else { return "Time unknown" }
        let start = calendar.startOfDay(for: date)
        let today = calendar.startOfDay(for: now)
        if let days = calendar.dateComponents([.day], from: start, to: today).day {
            if days == 0 { return "Today" }
            if days == 1 { return "Yesterday" }
            if days > 1 { return "\(days) days ago" }
        }
        return fullDate(date, calendar: calendar)
    }

    private static func fullDate(_ date: Date, calendar: Calendar) -> String {
        date.formatted(Date.FormatStyle(date: .complete, time: .omitted, calendar: calendar, timeZone: calendar.timeZone))
    }

    var body: some View {
        let title = Self.title(day.id, now: now, calendar: calendar)
        let events = day.events.count == 1 ? "1 event" : "\(day.events.count) events"
        let facts = FeedHeadingFacts.day(day)
        HStack(spacing: 8) {
            Text(verbatim: title).font(look.ui(12, .semibold)).layoutPriority(1)
            Rectangle().fill(look.line).frame(height: 1)
            if let facts {
                Text(verbatim: facts).font(look.ui(11)).monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("\(day.events.count)").font(look.mono(11)).fixedSize()
        }
        .foregroundStyle(look.soft).padding(.vertical, 4)
        .help(day.id.map { Self.fullDate($0, calendar: calendar) } ?? title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: day.id.map { Self.fullDate($0, calendar: calendar) } ?? title))
        .accessibilityValue(Text(verbatim: [events, facts].compactMap { $0 }.joined(separator: ", ")))
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("feed.day.heading")
    }
}
