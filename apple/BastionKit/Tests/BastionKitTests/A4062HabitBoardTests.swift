import Testing
@testable import BastionKit

private func fixture() -> (BNHabitBook, BNProject) {
    var project = BNProject()
    project.projectID = BastionID.make()
    project.createdMs = Limits.habitEpochMs
    project.name = "Calendar"
    var book = BNHabitBook()
    book.revision = BastionID.make()
    book.checkedMs = Limits.habitEpochMs + Limits.habitWeekMs
    var row = BNHabit()
    row.task.name = "Follow up"
    row.task.habitID = BastionID.make()
    row.task.projectID = project.projectID
    row.task.projectCreatedMs = project.createdMs
    row.task.projectName = project.name
    row.createdMs = book.checkedMs
    row.nextMs = book.checkedMs + Limits.habitWeekMs
    book.habits = [row]
    return (book, project)
}

@Test @MainActor func a4062_boardUsesExactProjectsAndLeavesReplacedHistoryReadable() throws {
    let (book, project) = fixture()
    var replaced = project
    replaced.createdMs += 1
    var chief = project
    chief.chief = true
    for projects in [[], [chief], [project, replaced], [project, project]] {
        let board = HabitRows(book, projects: projects)
        #expect(board.choices.isEmpty)
        let row = try #require(board.sorted.first)
        #expect(row.project == nil)
        #expect(row.next == nil)
        #expect(row.projectName == project.name)
    }
    #expect(HabitRows(book, projects: [replaced]).sorted.first?.project == nil)
    var renamed = project
    renamed.name = "Renamed"
    let available = HabitRows(book, projects: [renamed])
    #expect(available.sorted.first?.projectName == renamed.name)
    #expect(available.choices == [renamed])
    var draft = book.habits[0].task
    draft.habitID = BastionID.make()
    draft.projectName = renamed.name
    #expect(HabitBook.request(.create(draft), in: book) != nil)
    draft.name = " "
    #expect(HabitBook.request(.create(draft), in: book) == nil)
}

@Test func a4062_skipAllDisplaysFollowingWeekAndPausedComesLast() throws {
    let (source, project) = fixture()
    var book = source
    var paused = book.habits[0]
    paused.task.habitID = BastionID.make()
    paused.nextMs = 0
    book.habits.insert(paused, at: 0)
    let active = try #require(HabitRows(book, projects: [project]).sorted.first)
    #expect(active.slots.count == Limits.habitUpcoming)
    #expect(active.next == book.habits[1].nextMs)
    #expect(active.status.hasSuffix(" UTC"))
    book.habits[1].skippedMs = active.slots
    let board = HabitRows(book, projects: [project])
    let following = try #require(active.slots.last) + Limits.habitWeekMs
    #expect(board.sorted.first?.next == following)
    #expect(board.sorted.last?.slots == [])
    #expect(board.total == "1 / 2")
    #expect(board.position(active.id, forward: false) == active.id)
    #expect(board.position(active.id, forward: true) == paused.task.habitID)
    #expect(board.position(paused.task.habitID, forward: true) == paused.task.habitID)
    #expect(board.position(paused.task.habitID, forward: false) == active.id)
    #expect(HabitRows(BNHabitBook(), projects: []).position(nil, forward: false) == nil)
}
