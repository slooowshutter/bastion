import AppKit
import OSAKit
import Testing

@testable import BastionMacUI

private func agenda() throws -> HomeAgenda {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Europe/Paris"))
    calendar.firstWeekday = 2
    let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 27, hour: 10)))
    return HomeAgenda(now: now, calendar: calendar)
}

@Test func a4719_agendaUsesLocalWeekIncludingDaylightSavingAndPrioritizesUpcomingMeetings() throws {
    let agenda = try agenda()
    let monday = try #require(agenda.week?.end)
    #expect(agenda.calendar.component(.weekday, from: monday) == agenda.calendar.firstWeekday)
    #expect(agenda.calendar.component(.hour, from: monday) == 0)
    func event(_ title: String, _ day: Int, _ hour: Int, invited: Bool = false, repeats: Bool = false) throws -> HomeEvent {
        let start = try #require(agenda.calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour)))
        return HomeEvent(id: "series", title: title, location: "Studio", start: start, end: start.addingTimeInterval(3600),
                         allDay: false, meeting: invited, recurring: repeats)
    }
    let rows = try agenda.events([
        event("Earlier", 27, 8), event("Lunch", 27, 12), event("In progress", 27, 10),
        event("Presentation", 29, 23), event("Team", 28, 12, invited: true), event("Daily standup", 28, 8, invited: true, repeats: true),
        event("Lunch", 28, 11), event("Review", 30, 0), event("Yesterday", 26, 19),
    ])
    #expect(rows.map(\.title) == ["In progress", "Lunch", "Team", "Presentation", "Earlier"])
    #expect(rows.first?.emphasized == true)
    #expect(rows.filter { $0.detail.contains("Prepare") }.map(\.title) == ["Team", "Presentation"])
    #expect(Set(rows.map(\.id)).count == rows.count)
}

@Test func a4719_remindersHandleDateOnlyTimedAndUnscheduledItems() throws {
    let agenda = try agenda()
    let today = agenda.calendar.dateComponents([.year, .month, .day], from: agenda.now)
    var morning = today
    morning.hour = 8
    var yesterday = today
    yesterday.day = 26
    func reminder(_ name: String, _ due: DateComponents?) -> HomeReminder {
        HomeReminder(id: name, title: name, list: "Personal", due: due)
    }
    let rows = agenda.reminders([reminder("Unscheduled", nil), reminder("Today", today), reminder("Morning", morning), reminder("Old", yesterday)])
    #expect(rows.first?.title == "Old")
    #expect(rows.map(\.title) == ["Old", "Morning", "Today", "Unscheduled"])
    #expect(rows.last?.title == "Unscheduled")
    #expect(rows.filter(\.emphasized).map(\.title) == ["Old", "Morning"])
    #expect(rows.first { $0.title == "Today" }?.when == "Today")
    #expect(rows.first { $0.title == "Today" }?.nextChange == nil)
    #expect(rows.last?.when == "")
    #expect(rows.first?.url?.scheme == "x-apple-reminderkit")
}

@Test func a4719_mailRulesRankFlagsFilterAutomationAndConstrainModelResults() throws {
    let date = try agenda().now
    func message(_ subject: String, sender: String = "Maya <maya@example.invalid>", flagged: Bool = false) -> HomeMailMessage {
        HomeMailMessage(id: subject, sender: sender, subject: subject, flagged: flagged, received: date)
    }
    let candidates = HomeMailMessage.candidates([
        message("Weekly notes"), message("Please confirm"), message("Please confirm"), message("Urgent?", sender: "no-reply@example.invalid"),
        message("Quote", flagged: true), message("Can you join?"), message("Reminder", sender: "notifications@example.invalid"),
    ])
    let items = HomeMailMessage.replies(candidates)
    #expect(items.first?.title == "Quote")
    #expect(items.first?.detail == "Maya")
    #expect(Set(items.map(\.title)) == ["Quote", "Please confirm", "Can you join?"])
    let index = try #require(candidates.firstIndex { $0.subject == "Weekly notes" })
    let matches = HomeMailMessage.replies(candidates, additional: [index, -1, candidates.count])
    #expect(matches.count == items.count + 1)
    #expect(matches.allSatisfy { $0.url?.scheme == "message" && $0.url?.query == nil })
}

@Test func a4719_theMailReaderCompilesWithoutOpeningMail() throws {
    let language = try #require(OSALanguage(forName: "JavaScript"))
    let source = HomeMail.query(since: try agenda().now)
    let script = OSAScript(source: source, language: language)
    var issue: NSDictionary?
    #expect(script.compileAndReturnError(&issue))
    #expect(issue == nil)
}

@MainActor @Test func a4719_connectionsAreOptionalAndIsolatedFromSystemPermissions() async {
    let defaults = MemoryDefaults()
    let access = HomeAccess(defaults: defaults)
    #expect(access.enabled.isEmpty && access.classifier == .rules)
    for source in HomeSource.allCases { await access.connect(source) }
    #expect(access.enabled.isEmpty && access.asking == nil)
    defaults.set(true, forKey: HomeSource.reminders.key)
    access.classifier = .intelligence
    let restored = HomeAccess(defaults: defaults)
    #expect(restored.classifier == .intelligence)
    #expect(restored.enabled == [.reminders])
    restored.disconnect(.reminders)
    #expect(HomeAccess(defaults: defaults).enabled.isEmpty)
}

@MainActor @Test func a4719_resetStopsReadingAllSourcesAndResetsClassifier() {
    let defaults = MemoryDefaults()
    for source in HomeSource.allCases { defaults.set(true, forKey: source.key) }
    let settings = AppearanceSettings(defaults: defaults)
    settings.home.classifier = .intelligence
    #expect(settings.isChanged)
    settings.restore()
    let fresh = AppearanceSettings(defaults: defaults)
    #expect(!fresh.isChanged)
    #expect(fresh.home.enabled.isEmpty && fresh.home.classifier == .rules)
}

@MainActor @Test func a4719_theWelcomePageOffersConnectionsWithoutAddingARequiredStep() {
    let view = GetStartedView()
    func containsCard(_ view: NSView) -> Bool {
        view is GetStartedHome || view.subviews.contains { containsCard($0) }
    }
    #expect(containsCard(view))
    #expect(view.model.progress.current == .welcome)
    #expect(HomeAccess.shared.asking == nil)
}
