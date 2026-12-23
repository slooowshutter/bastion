import EventKit
import Foundation

enum HomeSource: String, CaseIterable, Identifiable, Sendable {
    case mail, calendar, reminders

    var id: String { rawValue }
    var key: String { "home.sources.\(rawValue)" }
    var name: String {
        switch self {
        case .mail: "Apple Mail"
        case .calendar: "Calendar"
        case .reminders: "Reminders"
        }
    }

    var heading: String {
        switch self {
        case .mail: "Needs a reply"
        case .calendar: "Coming up"
        case .reminders: "Reminders"
        }
    }

    var detail: String {
        switch self {
        case .mail: "Find unanswered requests from the past week using senders, subjects and flags. Connecting opens Mail."
        case .calendar: "See today’s events and meetings to prepare for later this week."
        case .reminders: "See incomplete reminders, starting with what’s overdue or due today."
        }
    }

    var empty: String {
        switch self {
        case .mail: "No likely replies in the past week."
        case .calendar: "No events today or meetings to prepare for this week."
        case .reminders: "No outstanding reminders."
        }
    }

    var symbol: String {
        switch self {
        case .mail: "envelope"
        case .calendar: "calendar"
        case .reminders: "checklist"
        }
    }
}

struct HomeAgendaItem: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let detail: String
    let when: String
    var emphasized = false
    var url: URL?
    var nextChange: Date?
    var eventDate: Date?

    // Keep an identifier from Mail or EventKit inside a single path component.
    static func link(_ prefix: String, _ id: String) -> URL? {
        guard !id.isEmpty, let path = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        return URL(string: prefix + path)
    }
}

struct HomeEvent: Sendable {
    let id: String
    let title: String
    let location: String
    let start: Date
    let end: Date
    let allDay: Bool
    let meeting: Bool
    let recurring: Bool

    var needsPreparation: Bool {
        if meeting && !recurring { return true }
        return ["review", "interview", "presentation", "demo", "kickoff", "deadline", "workshop", "board meeting", "prepare", "entretien", "présentation"]
            .contains { title.localizedStandardContains($0) }
    }
}

struct HomeReminder: Sendable {
    let id: String
    let title: String
    let list: String
    let due: DateComponents?
}

struct HomeAgenda: Sendable {
    let now: Date
    let calendar: Calendar

    var week: DateInterval? { calendar.dateInterval(of: .weekOfYear, for: now) }

    private func time(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(timeZone: calendar.timeZone).hour().minute())
    }

    func events(_ events: [HomeEvent]) -> [HomeAgendaItem] {
        guard let week else { return [] }
        let today = calendar.startOfDay(for: now)
        let relevant = events.filter {
            $0.end > today && $0.start < week.end && ($0.start <= now || calendar.isDate($0.start, inSameDayAs: now) || $0.needsPreparation)
        }
        // Keep earlier events accessible without pushing the next meeting down.
        return relevant.sorted { lhs, rhs in
            if (lhs.end <= now) != (rhs.end <= now) { return rhs.end <= now }
            return lhs.start < rhs.start
        }.map { event in
            let later = event.start > now && !calendar.isDate(event.start, inSameDayAs: now)
            let day = later ? event.start.formatted(Date.FormatStyle(timeZone: calendar.timeZone).weekday()) + " · " : ""
            let ongoing = !event.allDay && event.start <= now && now < event.end
            let label = event.allDay ? "All day" : ongoing ? "Now · until \(time(event.end))" : time(event.start)
            let detail = [later ? "Prepare" : event.end <= now ? "Ended" : "", event.location].filter { !$0.isEmpty }.joined(separator: " · ")
            return HomeAgendaItem(
                id: "\(event.id)-\(event.start.timeIntervalSinceReferenceDate)", title: event.title, detail: detail,
                when: day + label, emphasized: ongoing, url: HomeAgendaItem.link("ical://ekevent/", event.id),
                nextChange: event.start > now ? event.start : event.end > now ? event.end : nil, eventDate: event.start)
        }
    }

    func reminders(_ reminders: [HomeReminder]) -> [HomeAgendaItem] {
        return reminders.map { reminder in
            let due = reminder.due.flatMap { calendar.date(from: $0) }
            let timed = reminder.due?.hour != nil
            // A date-only reminder is due through the end of its day.
            let deadline = due.flatMap { timed ? $0 : calendar.dateInterval(of: .day, for: $0)?.end }
            return (reminder, due, deadline ?? .distantFuture)
        }.sorted { $0.2 < $1.2 }.map { reminder, due, deadline in
            let timed = reminder.due?.hour != nil
            let overdue = deadline <= now
            var when = ""
            if let due {
                let date = due.formatted(Date.FormatStyle(timeZone: calendar.timeZone).month().day())
                when = calendar.isDate(due, inSameDayAs: now) ? "Today" : date
                if timed { when += " · \(time(due))" }
                if overdue { when = "Overdue · \(when)" }
            }
            return HomeAgendaItem(
                id: reminder.id, title: reminder.title, detail: reminder.list, when: when, emphasized: overdue,
                url: HomeAgendaItem.link("x-apple-reminderkit://REMCDReminder/", reminder.id),
                nextChange: timed && !overdue ? due : nil)
        }
    }
}

/// EventKit's event query is synchronous. Only send the fields Home displays back to the main actor.
actor HomeEventReader {
    static let shared = HomeEventReader()
    private let store = EKEventStore()

    func events(_ agenda: HomeAgenda) throws -> [HomeAgendaItem] {
        try Task.checkCancellation()
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { throw HomeAccessError.denied(.calendar) }
        guard let end = agenda.week?.end else { throw HomeAccessError.dates }
        let predicate = store.predicateForEvents(withStart: agenda.calendar.startOfDay(for: agenda.now), end: end, calendars: nil)
        let events = store.events(matching: predicate).compactMap { event -> HomeEvent? in
            guard event.status != .canceled, let start = event.startDate, let end = event.endDate,
                  event.attendees?.contains(where: { $0.isCurrentUser && $0.participantStatus == .declined }) != true else { return nil }
            return HomeEvent(
                id: event.eventIdentifier ?? event.calendarItemIdentifier, title: event.title ?? "Untitled event", location: event.location ?? "",
                start: start, end: end, allDay: event.isAllDay,
                meeting: event.attendees?.contains { !$0.isCurrentUser } == true && event.availability != .free,
                recurring: event.hasRecurrenceRules)
        }
        return agenda.events(events)
    }

    func reminders(_ agenda: HomeAgenda) async throws -> [HomeAgendaItem] {
        try Task.checkCancellation()
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else { throw HomeAccessError.denied(.reminders) }
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let values: [HomeReminder] = try await withCheckedThrowingContinuation { continuation in
            store.fetchReminders(matching: predicate) { rows in
                guard let rows else {
                    continuation.resume(throwing: HomeAccessError.reminders)
                    return
                }
                continuation.resume(returning: rows.compactMap {
                    guard !$0.isCompleted else { return nil }
                    return HomeReminder(id: $0.calendarItemIdentifier, title: $0.title ?? "Untitled reminder",
                                        list: $0.calendar.title, due: $0.dueDateComponents)
                })
            }
        }
        return agenda.reminders(values)
    }
}
