import Testing
@testable import BastionKit

@MainActor private final class DetailFixture {
    let first = Limits.habitEpochMs + 2 * Limits.habitWeekMs
    var project = BNProject()
    var habit = BNHabit()
    var checked = Limits.habitEpochMs + Limits.habitWeekMs
    var actions: [BNChangeHabit.OneOf_Action] = []

    init() {
        project.name = "Reports"
        project.projectID = BastionID.make()
        project.createdMs = Limits.habitEpochMs
        habit.task.name = "Weekly review"
        habit.task.habitID = BastionID.make()
        habit.task.projectID = project.projectID
        habit.task.projectName = project.name
        habit.task.projectCreatedMs = project.createdMs
        habit.createdMs = checked
        habit.nextMs = first
    }

    func detail() throws -> HabitBoardDetail {
        var book = BNHabitBook()
        book.checkedMs = checked
        book.habits = [habit]
        book.revision = BastionID.make()
        let row = try #require(HabitRows(book, projects: [project]).sorted.first)
        return HabitBoardDetail(row: row, checked: checked) { self.actions.append($0) }
    }
}

@Test @MainActor func a4100_pauseResumeAndRunUseOneExactActionAndKeepTheDisplayedSchedule() throws {
    let f = DetailFixture()
    let id = f.habit.task.habitID
    let active = try f.detail()
    #expect(active.upcomingMessage == nil)
    active.changeSchedule()
    #expect(f.actions == [.pause(id)])
    #expect(active.row.next == f.first)

    f.habit.nextMs = 0
    let paused = try f.detail()
    #expect(paused.upcomingMessage == "Paused")
    #expect(paused.slotAction(f.first) == nil)
    paused.runNow()
    paused.changeSchedule()
    #expect(f.actions == [.pause(id), .runNow(id), .resume(id)])
    #expect(paused.row.paused)
}

@Test @MainActor func a4100_replacedProjectAllowsPauseOnly() throws {
    let f = DetailFixture()
    f.project.createdMs += 1
    let active = try f.detail()
    #expect(active.upcomingMessage == "Nothing coming")
    #expect(active.canChangeSchedule)
    #expect(active.slotAction(f.first) == nil)
    active.runNow()
    active.changeSchedule()

    f.habit.nextMs = 0
    let paused = try f.detail()
    #expect(paused.upcomingMessage == "Paused")
    #expect(!paused.canChangeSchedule)
    paused.changeSchedule()
    paused.runNow()
    #expect(f.actions == [.pause(f.habit.task.habitID)])
}

@Test @MainActor func a4100_skippedStatusRemainsVisibleAcrossExpiryAndOnlyFutureSlotsCanChange() throws {
    let f = DetailFixture()
    let next = f.first + Limits.habitWeekMs
    f.habit.skippedMs = [f.first, next]
    f.checked = f.first
    let detail = try f.detail()
    #expect(detail.slotStatus(f.first) == "Skipped")
    #expect(detail.slotStatus(next) == "Skipped")
    #expect(detail.slotAction(f.first) == nil)
    #expect(detail.slotAction(next + 1) == nil)
    var slot = BNHabitSlot()
    slot.habitID = f.habit.task.habitID
    slot.atMs = next
    #expect(detail.slotAction(next) == .restore(slot))
    slot.atMs += Limits.habitWeekMs
    #expect(detail.slotAction(slot.atMs) == .skip(slot))
    #expect(f.actions.isEmpty)
}

@Test @MainActor func a4100_relativeTimesAndExpiredSlotsFollowTheHostRead() throws {
    let f = DetailFixture()
    let initial = try f.detail()
    #expect(HabitRow.date(f.first).hasSuffix(" UTC"))
    f.checked = f.first - Limits.habitBucketMs
    let later = try f.detail()
    #expect(initial.slotStatus(f.first) != later.slotStatus(f.first))
    f.checked = f.first + 1
    let expired = try f.detail()
    #expect(expired.slotStatus(f.first) == "Pending")
    #expect(expired.slotAction(f.first) == nil)
    #expect(expired.upcomingMessage == nil)
    f.checked = try #require(expired.row.slots.last)
    let none = try f.detail()
    #expect(none.upcomingMessage == "Nothing coming")
}
