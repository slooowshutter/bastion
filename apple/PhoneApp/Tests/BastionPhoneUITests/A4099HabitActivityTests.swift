import Testing
import BastionKit
@testable import BastionPhoneUI

@Test
func a4099_fixtureReadsOnlyTheCurrentHabitsRevisionAndKeepsTheManualReport() async throws {
    let empty = BNReadHabitActivity()
    #expect(await FixtureWorld(habits: false).readHabitActivity(empty) == nil)

    let world = FixtureWorld(habits: true)
    let initial = try #require(await world.readHabitActivity(empty))
    #expect(initial.revision.isEmpty)
    #expect(initial.calls.count == Int(Limits.habitPastMs / Limits.habitBucketMs))
    #expect(initial.calls.allSatisfy { $0 == 0 })
    #expect(await world.habitReads == 0)

    let snapshot = await world.hostState().snapshot
    let project = try #require(snapshot.projects.first { BastionID.isValid($0.projectID) && !$0.chief })
    var draft = BNHabitDraft()
    draft.projectID = project.projectID
    draft.projectName = project.name
    draft.projectCreatedMs = project.createdMs
    draft.habitID = BastionID.make()
    draft.name = "Weekly sample"
    var create = BNChangeHabit()
    create.action = .create(draft)
    try #require(await world.changeHabit(create))
    #expect(await world.readHabitActivity(empty) == nil)

    let created = try #require(await world.listHabits())
    var read = BNReadHabitActivity()
    read.expectedRevision = created.revision
    #expect(await world.readHabitActivity(read)?.revision == created.revision)
    var run = BNChangeHabit()
    run.expectedRevision = created.revision
    run.action = .runNow(draft.habitID)
    try #require(await world.changeHabit(run))
    #expect(await world.readHabitActivity(read) == nil)

    let updated = try #require(await world.listHabits())
    let report = try #require(updated.habits.first?.history.first)
    read.expectedRevision = updated.revision
    let activity = try #require(await world.readHabitActivity(read))
    #expect(activity.revision == updated.revision)
    #expect(activity.calls == initial.calls)
    #expect(activity.checkedMs >= updated.checkedMs)
    #expect(report.manual && report.ranMs <= activity.checkedMs)
    #expect(report.ranMs >= activity.checkedMs - Limits.habitPastMs)
    #expect(await world.habitReads == 2)
    let after = try #require(await world.listHabits())
    #expect(after.revision == updated.revision)
    #expect(after.habits == updated.habits)
}
