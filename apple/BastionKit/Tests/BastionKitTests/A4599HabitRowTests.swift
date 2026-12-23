import SwiftUI
import Testing
@testable import BastionKit

private struct Schedule99 {
    let project: BNProject
    var habit: BNHabit
    let slot = Limits.habitEpochMs + 3 * Limits.habitWeekMs

    init() {
        project = .with {
            $0.projectID = BastionID.make()
            $0.name = "Mountain weather"
            $0.createdMs = Limits.habitEpochMs
        }
        habit = BNHabit()
        habit.task.habitID = BastionID.make()
        habit.task.name = "Weekly activity"
        habit.task.projectID = project.projectID
        habit.task.projectName = project.name
        habit.task.projectCreatedMs = project.createdMs
        habit.createdMs = project.createdMs
        habit.nextMs = slot
    }

    func rows(checked: UInt64) -> HabitRows {
        let snapshot = BNHabitBook.with {
            $0.checkedMs = checked
            $0.habits = [habit]
        }
        return HabitRows(snapshot, projects: [project])
    }
}

@MainActor @Test func a4599_nextReportUsesTheHostReadAndTheFirstUnskippedSlot() throws {
    var f = Schedule99()
    let checked = f.slot - Limits.habitBucketMs
    let rows = f.rows(checked: checked)
    let row = try #require(rows.sorted.first)
    let detail = HabitBoardDetail(row: row, checked: checked) { _ in Issue.record("No action on display") }
    let expected = "\(HabitRow.date(f.slot)) · \(detail.slotStatus(f.slot))"
    #expect(HabitRow.cadence == "Every Monday at 06:00 UTC")
    #expect(row.schedule(checked: checked) == expected)
    #expect(rows.outlook(checked: checked, machine: "Box") == "Next · Weekly activity · \(expected)")
    #expect(row.schedule(checked: f.slot - Limits.habitWeekMs) != expected)
    for now in [f.slot, f.slot + 1] {
        #expect(row.schedule(checked: now) == "\(HabitRow.date(f.slot)) · Pending")
        #expect(rows.outlook(checked: now, machine: "Box") == "Waiting for Box to check the schedule.")
    }
    f.habit.skippedMs = row.slots
    let skipped = f.rows(checked: f.slot)
    let following = try #require(row.slots.last) + Limits.habitWeekMs
    #expect(skipped.outlook(checked: f.slot, machine: "Box").contains(HabitRow.date(following)))
}

@MainActor @Test func a4599_unavailableActiveProjectsPrecedePausedHabitsButOfferNoRun() {
    let f = Schedule99()
    var paused = f.habit
    paused.task.habitID = BastionID.make()
    paused.nextMs = 0
    var unavailable = f.habit
    unavailable.task.habitID = BastionID.make()
    unavailable.task.projectCreatedMs += 1
    unavailable.createdMs += 1
    var book = BNHabitBook.with {
        $0.checkedMs = f.slot - Limits.habitBucketMs
        $0.habits = [paused, unavailable]
    }
    let inactive = HabitRows(book, projects: [f.project])
    #expect(inactive.sorted.map(\.id) == [unavailable.task.habitID, paused.task.habitID])
    let states = inactive.sorted.map { $0.schedule(checked: book.checkedMs) }
    #expect(states == ["Project unavailable", "Paused"])
    #expect(inactive.outlook(checked: book.checkedMs, machine: "Box") == "Nothing coming")
    book.habits.append(f.habit)
    let all = HabitRows(book, projects: [f.project])
    #expect(all.sorted.first?.id == f.habit.task.habitID)
    #expect(all.total == "2 / 3")
    #expect(all.position(f.habit.task.habitID, forward: true) == unavailable.task.habitID)
    #expect(all.position(unavailable.task.habitID, forward: true) == paused.task.habitID)
}

@MainActor @Test func a4599_lastReportUsesExecutionOrderAndDescribesOnlyActualFailures() {
    var f = Schedule99()
    @MainActor func latest() -> String { HabitRow(habit: f.habit, project: nil).latestReport }
    #expect(latest() == "No reports yet.")
    var weekly = BNHabitRun()
    weekly.toMs = f.slot - Limits.habitWeekMs
    weekly.ranMs = weekly.toMs + Limits.habitBucketMs
    weekly.fromMs = weekly.toMs - Limits.habitWeekMs
    f.habit.lastSlotMs = weekly.toMs
    f.habit.history = [weekly]
    #expect(latest() == "Weekly report · \(HabitRow.date(weekly.ranMs)) · \(weekly.calls.formatted()) tool calls")
    var manual = weekly
    manual.manual = true
    manual.ranMs = manual.toMs
    manual.workspaces = 1
    manual.calls = 2
    manual.failedCalls = 1
    f.habit.history.insert(manual, at: 0)
    #expect(latest() == "\(HabitBoardDetail.summary(manual)), including \(manual.failedCalls.formatted()) failed call")
    f.habit.history[0].failedCalls = manual.calls
    #expect(latest().hasSuffix("including \(manual.calls.formatted()) failed calls"))
}

@MainActor @Test func a4599_compactLabelsGrowToFitTheLatestReportAtLargeTextSizes() throws {
    var f = Schedule99()
    f.habit.task.name = "Weekly overview of the work on the mountain weather forecast"
    f.habit.history = [.with {
        $0.manual = true
        $0.ranMs = f.slot - Limits.habitBucketMs
        $0.toMs = $0.ranMs
        $0.fromMs = $0.ranMs - Limits.habitWeekMs
        $0.workspaces = 1
        $0.calls = 24
        $0.failedCalls = 2
    }]
    let row = HabitRow(habit: f.habit, project: f.project)
    let label = HabitBoard.RowLabel(row: row, checked: f.slot - Limits.habitBucketMs)
    for type in [DynamicTypeSize.large, .accessibility3] {
        let compact = label.frame(width: 200).dynamicTypeSize(type)
        let wide = label.frame(width: 720).dynamicTypeSize(type)
        let summary = Text(verbatim: row.latestReport).font(.caption)
            .fixedSize(horizontal: false, vertical: true).frame(width: 200).dynamicTypeSize(type)
        let narrow = try #require(ImageRenderer(content: compact).cgImage)
        let full = try #require(ImageRenderer(content: wide).cgImage)
        let minimum = try #require(ImageRenderer(content: summary).cgImage)
        #expect(narrow.height > full.height && narrow.height > minimum.height)
    }
}
