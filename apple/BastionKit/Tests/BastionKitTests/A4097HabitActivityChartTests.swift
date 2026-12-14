import Testing
@testable import BastionKit

private struct ActivityFixture {
    let slot = Limits.habitEpochMs + 4 * Limits.habitWeekMs
    var project = BNProject()
    var book = BNHabitBook()
    var activity = BNHabitActivity()

    init() {
        project.projectID = BastionID.make()
        project.createdMs = Limits.habitEpochMs
        project.name = "Calendar"
        var habit = BNHabit()
        habit.task.name = "Follow up"
        habit.task.habitID = BastionID.make()
        habit.task.projectID = project.projectID
        habit.task.projectCreatedMs = project.createdMs
        habit.task.projectName = project.name
        habit.createdMs = project.createdMs
        habit.nextMs = slot
        book.habits = [habit]
        book.revision = BastionID.make()
        book.checkedMs = slot - Limits.habitFutureMs - 1
        activity.revision = book.revision
        activity.checkedMs = slot - Limits.habitFutureMs
        activity.calls = Array(repeating: 0, count: Int(Limits.habitPastMs / Limits.habitBucketMs))
    }

    var rows: HabitRows { HabitRows(book, projects: [project]) }
    var timeline: HabitActivityTimeline? { HabitActivityTimeline(snapshot: book, rows: rows, activity: activity) }

    func run(_ time: UInt64, scheduled: UInt64? = nil) -> BNHabitRun {
        var report = BNHabitRun()
        report.ranMs = time
        report.toMs = scheduled ?? time
        report.fromMs = report.toMs - Limits.habitWeekMs
        report.manual = scheduled == nil
        return report
    }
}

@Test func a4097_hostClockAnchorsBucketsAndUTCTicks() throws {
    var f = ActivityFixture()
    let empty = try #require(f.timeline)
    #expect(empty.end == f.slot)
    #expect(empty.checked == f.activity.checkedMs)
    #expect(empty.start == f.activity.checkedMs - Limits.habitPastMs)
    #expect(empty.fraction(empty.start) == 0)
    #expect(empty.fraction(empty.end) == 1)
    #expect(empty.heights.allSatisfy { $0 == 0 })
    #expect(empty.ticks.first == empty.start)
    #expect(empty.ticks.last == empty.end)
    #expect(HabitActivityTimeline.timestamp(Limits.habitEpochMs + 97) == "1970-01-05 06:00:00.097 UTC")

    f.activity.checkedMs += 1
    f.activity.calls[0] = 4
    f.activity.calls[f.activity.calls.count - 1] = 2
    let series = try #require(f.timeline)
    #expect(series.heights.first == 1)
    #expect(series.heights.dropFirst().dropLast().allSatisfy { $0 == 0 })
    #expect(series.heights.last == 0.5)
    #expect(series.ticks == Array(empty.ticks.dropFirst()))
    #expect(series.ticks.allSatisfy { $0 % Limits.habitAxisMs == 0 })
}

@Test func a4097_inclusiveEdgesUseActualRunTimeAndExcludePastSlots() throws {
    var f = ActivityFixture()
    let check = f.activity.checkedMs
    let start = check - Limits.habitPastMs
    f.book.habits[0].history = [f.run(check + 1), f.run(check), f.run(start), f.run(start - 1)]
    let chart = try #require(f.timeline)
    #expect(chart.marks.map(\.time) == [start, check, f.slot])
    #expect(chart.marks.map(\.kind) == [.manual, .manual, .upcoming])
    f.activity.checkedMs -= 1
    #expect(f.timeline?.marks.map(\.time) == [start - 1, start])
    f.activity.checkedMs = f.slot
    #expect(f.timeline?.marks.isEmpty == true)
    f.activity.checkedMs += 1
    let delayed = f.run(f.slot + 1, scheduled: f.slot)
    f.book.habits[0].history = [delayed]
    let marked = try #require(f.timeline?.marks.first)
    #expect(marked.kind == .scheduled)
    #expect(marked.time == delayed.ranMs)
    #expect(marked.label.contains(HabitActivityTimeline.timestamp(delayed.ranMs)))
    #expect(f.timeline?.marks.count == 1)
}

@Test func a4097_pausedSkippedOrReplacedStillShowFinishedReports() {
    var f = ActivityFixture()
    let history = f.run(f.activity.checkedMs - 1)
    f.book.habits[0].history = [history]
    f.book.habits[0].skippedMs = [f.slot]
    #expect(f.timeline?.marks.map(\.time) == [history.ranMs])
    f.book.habits[0].skippedMs = []
    f.book.habits[0].nextMs = 0
    #expect(f.timeline?.marks.map(\.time) == [history.ranMs])
    f.book.habits[0].nextMs = f.slot
    f.project.createdMs += 1
    #expect(f.timeline?.marks.map(\.time) == [history.ranMs])
}

@Test @MainActor func a4097_collisionMenusKeepTimesAndSelectEachExactHabit() throws {
    var f = ActivityFixture()
    let run = f.run(f.activity.checkedMs)
    f.book.habits[0].history = [run, run]
    var other = f.book.habits[0]
    other.task.habitID = BastionID.make()
    other.task.name = "Other"
    other.history = [run]
    f.book.habits.append(other)
    let timeline = try #require(f.timeline)
    let groups = timeline.groups(width: 240, target: 44)
    #expect(groups.count == 2)
    #expect(groups[0].first.time == run.ranMs)
    #expect(groups[0].others.count == 2)
    #expect(groups[1].first.time == f.slot)
    #expect(groups[1].others.count == 1)
    #expect(Set(timeline.marks.map(\.id)).count == 5)
    #expect(timeline.groups(width: 40, target: 44).count == 1)
    var selected: [String] = []
    let chart = HabitActivityChart(snapshot: f.book, rows: f.rows, activity: f.activity) { selected.append($0) }
    for group in groups {
        for mark in [group.first] + group.others { chart.select(mark) }
    }
    #expect(selected == timeline.marks.map(\.habitID))
    #expect(selected.filter { $0 == other.task.habitID }.count == 2)
    f.activity.revision = BastionID.make()
    let stale = HabitActivityChart(snapshot: f.book, rows: f.rows, activity: f.activity) { selected.append($0) }
    stale.select(groups[0].first)
    #expect(selected.count == 5)
}

@Test func a4097_rejectsImpossibleOrIncompleteObservations() {
    var f = ActivityFixture()
    f.activity.checkedMs = .max
    #expect(f.timeline == nil)
    f.activity.checkedMs = Limits.habitPastMs - 1
    #expect(f.timeline == nil)
    f.activity.checkedMs = Limits.habitPastMs
    #expect(f.timeline?.start == 0)
    f.activity.calls.removeLast()
    #expect(f.timeline == nil)
}
