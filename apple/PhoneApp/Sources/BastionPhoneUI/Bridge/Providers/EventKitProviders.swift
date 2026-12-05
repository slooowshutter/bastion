import EventKit
import Foundation

// Part 26 (CONTRACTS-26.md): Reminders and Calendar providers backed by EventKit.
// EventKit works natively on both iOS and macOS.

private final class EventStoreBox: @unchecked Sendable {
    let store = EKEventStore()
}

/// Reminders provider (`source: "reminders"`).
public final class RemindersProvider: PhoneSourceProvider, Sendable {
    public let source: PhoneSource = .reminders
    private let box = EventStoreBox()

    public init() {}

    public func permissionState() async -> PhonePermissionState {
        mapAuth(EKEventStore.authorizationStatus(for: .reminder))
    }

    public func requestPermission() async -> PhonePermissionState {
        do {
            let granted = try await box.store.requestFullAccessToReminders()
            return granted ? .allowed : mapAuth(EKEventStore.authorizationStatus(for: .reminder))
        } catch {
            return mapAuth(EKEventStore.authorizationStatus(for: .reminder))
        }
    }

    public func handle(action: String, params: [String: BridgeJSON]) async -> PhoneQueryOutput {
        guard await permissionState() == .allowed else {
            return .failure("Reminders access is not granted on this iPhone.")
        }
        switch action {
        case "list_lists":
            return listLists()
        case "list":
            return await listReminders(params)
        case "create":
            return createReminder(params)
        case "complete":
            return completeReminder(params)
        case "update":
            return updateReminder(params)
        case "delete":
            return deleteReminder(params)
        default:
            return .failure("Unknown reminders action '\(action)'. Valid: \(source.actions.joined(separator: ", ")).")
        }
    }

    private func listLists() -> PhoneQueryOutput {
        let lists = box.store.calendars(for: .reminder).map { cal -> BridgeJSON in
            .object([
                "id": .string(cal.calendarIdentifier),
                "title": .string(cal.title),
                "source": .string(cal.source?.title ?? ""),
                "allows_modifications": .bool(cal.allowsContentModifications),
            ])
        }
        return .success(.object(["lists": .array(lists), "count": .int(lists.count)]))
    }

    private func listReminders(_ params: [String: BridgeJSON]) async -> PhoneQueryOutput {
        let targetList = params["list"]?.stringValue?.lowercased()
        let calendars: [EKCalendar]?
        if let targetList, !targetList.isEmpty {
            let matched = box.store.calendars(for: .reminder).filter {
                $0.title.lowercased() == targetList || $0.calendarIdentifier.lowercased() == targetList
            }
            if matched.isEmpty {
                return .failure("No reminder list matching '\(targetList)'.")
            }
            calendars = matched
        } else {
            calendars = nil
        }
        let completedFilter = params["completed"]?.boolValue
        let dueBefore = BridgeDates.parse(params["due_before"]?.stringValue)
        let dueAfter = BridgeDates.parse(params["due_after"]?.stringValue)
        let query = params["query"]?.stringValue?.lowercased()
        let limit = max(1, min(params["limit"]?.intValue ?? 100, 500))

        let predicate = box.store.predicateForReminders(in: calendars)
        let items: [BridgeJSON] = await withCheckedContinuation { continuation in
            box.store.fetchReminders(matching: predicate) { fetched in
                var encoded: [BridgeJSON] = []
                for rem in fetched ?? [] {
                    if let completedFilter, rem.isCompleted != completedFilter { continue }
                    let dueDate = rem.dueDateComponents.flatMap { Calendar.current.date(from: $0) }
                    if let dueBefore, let d = dueDate, d > dueBefore { continue }
                    if let dueAfter, let d = dueDate, d < dueAfter { continue }
                    if let query, !query.isEmpty {
                        let hay = "\(rem.title ?? "") \(rem.notes ?? "")".lowercased()
                        if !hay.contains(query) { continue }
                    }
                    encoded.append(Self.encodeReminder(rem))
                    if encoded.count >= limit { break }
                }
                continuation.resume(returning: encoded)
            }
        }
        return .success(.object(["reminders": .array(items), "count": .int(items.count)]))
    }

    private func createReminder(_ params: [String: BridgeJSON]) -> PhoneQueryOutput {
        guard let title = params["title"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
            return .failure("title is required.")
        }
        let reminder = EKReminder(eventStore: box.store)
        reminder.title = title
        if let notes = params["notes"]?.stringValue { reminder.notes = notes }
        if let priority = params["priority"]?.intValue { reminder.priority = max(0, min(priority, 9)) }
        if let urlStr = params["url"]?.stringValue, let url = URL(string: urlStr) { reminder.url = url }
        if let dueDate = BridgeDates.parse(params["due_date"]?.stringValue) {
            reminder.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: dueDate)
            reminder.addAlarm(EKAlarm(absoluteDate: dueDate))
        }
        if let listName = params["list"]?.stringValue, !listName.isEmpty {
            let lower = listName.lowercased()
            if let cal = box.store.calendars(for: .reminder).first(where: {
                $0.title.lowercased() == lower || $0.calendarIdentifier.lowercased() == lower
            }) {
                reminder.calendar = cal
            } else {
                return .failure("No reminder list matching '\(listName)'.")
            }
        } else {
            reminder.calendar = box.store.defaultCalendarForNewReminders()
        }
        do {
            try box.store.save(reminder, commit: true)
            return .success(.object(["reminder": Self.encodeReminder(reminder)]))
        } catch {
            return .failure("Failed to create reminder: \(error.localizedDescription)")
        }
    }

    private func completeReminder(_ params: [String: BridgeJSON]) -> PhoneQueryOutput {
        guard let id = params["id"]?.stringValue, !id.isEmpty else {
            return .failure("id is required.")
        }
        guard let item = box.store.calendarItem(withIdentifier: id) as? EKReminder else {
            return .failure("No reminder found with id '\(id)'.")
        }
        let done = params["completed"]?.boolValue ?? true
        item.isCompleted = done
        item.completionDate = done ? Date() : nil
        do {
            try box.store.save(item, commit: true)
            return .success(.object(["reminder": Self.encodeReminder(item)]))
        } catch {
            return .failure("Failed to update reminder: \(error.localizedDescription)")
        }
    }

    private func updateReminder(_ params: [String: BridgeJSON]) -> PhoneQueryOutput {
        guard let id = params["id"]?.stringValue, !id.isEmpty else {
            return .failure("id is required.")
        }
        guard let item = box.store.calendarItem(withIdentifier: id) as? EKReminder else {
            return .failure("No reminder found with id '\(id)'.")
        }
        if let title = params["title"]?.stringValue { item.title = title }
        if let notes = params["notes"]?.stringValue { item.notes = notes }
        if let priority = params["priority"]?.intValue { item.priority = max(0, min(priority, 9)) }
        if let completed = params["completed"]?.boolValue {
            item.isCompleted = completed
            item.completionDate = completed ? Date() : nil
        }
        if let dueStr = params["due_date"]?.stringValue {
            if dueStr.isEmpty {
                item.dueDateComponents = nil
            } else if let due = BridgeDates.parse(dueStr) {
                item.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
            }
        }
        do {
            try box.store.save(item, commit: true)
            return .success(.object(["reminder": Self.encodeReminder(item)]))
        } catch {
            return .failure("Failed to update reminder: \(error.localizedDescription)")
        }
    }

    private func deleteReminder(_ params: [String: BridgeJSON]) -> PhoneQueryOutput {
        guard let id = params["id"]?.stringValue, !id.isEmpty else {
            return .failure("id is required.")
        }
        guard let item = box.store.calendarItem(withIdentifier: id) as? EKReminder else {
            return .failure("No reminder found with id '\(id)'.")
        }
        do {
            try box.store.remove(item, commit: true)
            return .success(.object(["deleted": .bool(true), "id": .string(id)]))
        } catch {
            return .failure("Failed to delete reminder: \(error.localizedDescription)")
        }
    }

    private static func encodeReminder(_ rem: EKReminder) -> BridgeJSON {
        var obj: [String: BridgeJSON] = [
            "id": .string(rem.calendarItemIdentifier),
            "title": .string(rem.title ?? ""),
            "list": .string(rem.calendar?.title ?? ""),
            "list_id": .string(rem.calendar?.calendarIdentifier ?? ""),
            "completed": .bool(rem.isCompleted),
            "priority": .int(rem.priority),
        ]
        if let notes = rem.notes, !notes.isEmpty { obj["notes"] = .string(notes) }
        if let due = rem.dueDateComponents.flatMap({ Calendar.current.date(from: $0) }) {
            obj["due_date"] = .string(BridgeDates.format(due))
        }
        if let completedAt = rem.completionDate {
            obj["completion_date"] = .string(BridgeDates.format(completedAt))
        }
        if let url = rem.url { obj["url"] = .string(url.absoluteString) }
        return .object(obj)
    }
}

/// Calendar provider (`source: "calendar"`).
public final class CalendarProvider: PhoneSourceProvider, Sendable {
    public let source: PhoneSource = .calendar
    private let box = EventStoreBox()

    public init() {}

    public func permissionState() async -> PhonePermissionState {
        mapAuth(EKEventStore.authorizationStatus(for: .event))
    }

    public func requestPermission() async -> PhonePermissionState {
        do {
            let granted = try await box.store.requestFullAccessToEvents()
            return granted ? .allowed : mapAuth(EKEventStore.authorizationStatus(for: .event))
        } catch {
            return mapAuth(EKEventStore.authorizationStatus(for: .event))
        }
    }

    public func handle(action: String, params: [String: BridgeJSON]) async -> PhoneQueryOutput {
        guard await permissionState() == .allowed else {
            return .failure("Calendar access is not granted on this iPhone.")
        }
        switch action {
        case "list_calendars":
            return listCalendars()
        case "list_events":
            return listEvents(params)
        case "create_event":
            return createEvent(params)
        case "update_event":
            return updateEvent(params)
        case "delete_event":
            return deleteEvent(params)
        default:
            return .failure("Unknown calendar action '\(action)'. Valid: \(source.actions.joined(separator: ", ")).")
        }
    }

    private func listCalendars() -> PhoneQueryOutput {
        let calendars = box.store.calendars(for: .event).map { cal -> BridgeJSON in
            .object([
                "id": .string(cal.calendarIdentifier),
                "title": .string(cal.title),
                "source": .string(cal.source?.title ?? ""),
                "allows_modifications": .bool(cal.allowsContentModifications),
            ])
        }
        return .success(.object(["calendars": .array(calendars), "count": .int(calendars.count)]))
    }

    private func listEvents(_ params: [String: BridgeJSON]) -> PhoneQueryOutput {
        let start = BridgeDates.parse(params["from"]?.stringValue) ?? Date()
        let end = BridgeDates.parse(params["to"]?.stringValue) ?? start.addingTimeInterval(7 * 86_400)
        let targetCal = params["calendar"]?.stringValue?.lowercased()
        let calendars: [EKCalendar]?
        if let targetCal, !targetCal.isEmpty {
            let matched = box.store.calendars(for: .event).filter {
                $0.title.lowercased() == targetCal || $0.calendarIdentifier.lowercased() == targetCal
            }
            if matched.isEmpty { return .failure("No calendar matching '\(targetCal)'.") }
            calendars = matched
        } else {
            calendars = nil
        }
        let predicate = box.store.predicateForEvents(withStart: start, end: end, calendars: calendars)
        let query = params["query"]?.stringValue?.lowercased()
        let limit = max(1, min(params["limit"]?.intValue ?? 100, 500))
        let events = box.store.events(matching: predicate)
            .sorted { $0.startDate < $1.startDate }
            .filter { event in
                guard let query, !query.isEmpty else { return true }
                let hay = "\(event.title ?? "") \(event.location ?? "") \(event.notes ?? "")".lowercased()
                return hay.contains(query)
            }
            .prefix(limit)
            .map(encodeEvent)
        return .success(.object([
            "from": .string(BridgeDates.format(start)),
            "to": .string(BridgeDates.format(end)),
            "events": .array(Array(events)),
            "count": .int(events.count),
        ]))
    }

    private func createEvent(_ params: [String: BridgeJSON]) -> PhoneQueryOutput {
        guard let title = params["title"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else {
            return .failure("title is required.")
        }
        guard let start = BridgeDates.parse(params["start"]?.stringValue) else {
            return .failure("start (ISO-8601 date) is required.")
        }
        let end = BridgeDates.parse(params["end"]?.stringValue) ?? start.addingTimeInterval(3600)
        let event = EKEvent(eventStore: box.store)
        event.title = title
        event.startDate = start
        event.endDate = max(end, start)
        event.isAllDay = params["all_day"]?.boolValue ?? false
        if let location = params["location"]?.stringValue { event.location = location }
        if let notes = params["notes"]?.stringValue { event.notes = notes }
        if let urlStr = params["url"]?.stringValue, let url = URL(string: urlStr) { event.url = url }
        if let calName = params["calendar"]?.stringValue, !calName.isEmpty {
            let lower = calName.lowercased()
            guard let cal = box.store.calendars(for: .event).first(where: {
                $0.title.lowercased() == lower || $0.calendarIdentifier.lowercased() == lower
            }) else {
                return .failure("No calendar matching '\(calName)'.")
            }
            event.calendar = cal
        } else {
            event.calendar = box.store.defaultCalendarForNewEvents
        }
        do {
            try box.store.save(event, span: .thisEvent, commit: true)
            return .success(.object(["event": encodeEvent(event)]))
        } catch {
            return .failure("Failed to create event: \(error.localizedDescription)")
        }
    }

    private func updateEvent(_ params: [String: BridgeJSON]) -> PhoneQueryOutput {
        guard let id = params["id"]?.stringValue, !id.isEmpty else {
            return .failure("id is required.")
        }
        guard let event = box.store.event(withIdentifier: id) else {
            return .failure("No calendar event found with id '\(id)'.")
        }
        if let title = params["title"]?.stringValue { event.title = title }
        if let start = BridgeDates.parse(params["start"]?.stringValue) { event.startDate = start }
        if let end = BridgeDates.parse(params["end"]?.stringValue) { event.endDate = end }
        if let location = params["location"]?.stringValue { event.location = location }
        if let notes = params["notes"]?.stringValue { event.notes = notes }
        do {
            try box.store.save(event, span: .thisEvent, commit: true)
            return .success(.object(["event": encodeEvent(event)]))
        } catch {
            return .failure("Failed to update event: \(error.localizedDescription)")
        }
    }

    private func deleteEvent(_ params: [String: BridgeJSON]) -> PhoneQueryOutput {
        guard let id = params["id"]?.stringValue, !id.isEmpty else {
            return .failure("id is required.")
        }
        guard let event = box.store.event(withIdentifier: id) else {
            return .failure("No calendar event found with id '\(id)'.")
        }
        do {
            try box.store.remove(event, span: .thisEvent, commit: true)
            return .success(.object(["deleted": .bool(true), "id": .string(id)]))
        } catch {
            return .failure("Failed to delete event: \(error.localizedDescription)")
        }
    }

    private func encodeEvent(_ event: EKEvent) -> BridgeJSON {
        var obj: [String: BridgeJSON] = [
            "id": .string(event.eventIdentifier ?? ""),
            "title": .string(event.title ?? ""),
            "calendar": .string(event.calendar?.title ?? ""),
            "start": .string(BridgeDates.format(event.startDate)),
            "end": .string(BridgeDates.format(event.endDate)),
            "all_day": .bool(event.isAllDay),
        ]
        if let location = event.location, !location.isEmpty { obj["location"] = .string(location) }
        if let notes = event.notes, !notes.isEmpty { obj["notes"] = .string(notes) }
        if let url = event.url { obj["url"] = .string(url.absoluteString) }
        if let attendees = event.attendees, !attendees.isEmpty {
            obj["attendees"] = .array(attendees.map { a in
                .object([
                    "name": .string(a.name ?? ""),
                    "url": .string(a.url.absoluteString),
                ])
            })
        }
        return .object(obj)
    }
}

private func mapAuth(_ status: EKAuthorizationStatus) -> PhonePermissionState {
    switch status {
    case .fullAccess, .authorized: .allowed
    case .notDetermined: .notAsked
    case .denied: .denied
    case .restricted, .writeOnly: .restricted
    @unknown default: .denied
    }
}
