import SwiftUI
import Testing
@testable import BastionKit

private func run4451(_ calls: UInt64, manual: Bool = true) -> BNHabitRun {
    .with {
        $0.ranMs = Limits.habitEpochMs + Limits.habitWeekMs
        $0.toMs = $0.ranMs
        $0.fromMs = Limits.habitEpochMs
        $0.manual = manual
        $0.calls = calls
    }
}

@Test @MainActor func a4451_collapsedReportsUseTheActualOriginUTCAndCompletedCalls() {
    let weekly = run4451(0, manual: false)
    let date = HabitRow.date(weekly.ranMs)
    #expect(date.hasSuffix(" UTC"))
    #expect(HabitBoardDetail.summary(weekly) == "Weekly report · \(date) · \(weekly.calls.formatted()) tool calls")
    let single = run4451(1)
    #expect(HabitBoardDetail.summary(single) == "Manual report · \(date) · \(single.calls.formatted()) tool call")
    var many = run4451(12_345)
    many.failedCalls = 2
    #expect(HabitBoardDetail.summary(many) == "Manual report · \(date) · \(many.calls.formatted()) tool calls")
}

@Test @MainActor func a4451_equalTimestampsKeepSeparateRowsAndResetOnInsertionEvictionOrSelection() throws {
    let id = BastionID.make()
    @MainActor func render(_ runs: [BNHabitRun], habitID: String) throws -> (id: HabitBoardDetail.HistoryID, height: Int) {
        var habit = BNHabit()
        habit.task.habitID = habitID
        habit.task.name = "Weekly review"
        habit.task.projectName = "Unavailable project"
        habit.createdMs = Limits.habitEpochMs
        habit.history = runs
        let detail = HabitBoardDetail(row: HabitRow(habit: habit, project: nil), checked: run4451(0).ranMs) { _ in
            Issue.record("Reading past reports must not change the habit")
        }
        let view = detail.frame(width: 280).dynamicTypeSize(.accessibility3)
        let image = try #require(ImageRenderer(content: view).cgImage)
        return (detail.historyID, image.height)
    }
    let zero = run4451(0)
    let latest = try render([zero], habitID: id)
    let pair = try render([zero, zero], habitID: id)
    let inserted = try render([zero, zero, zero], habitID: id)
    #expect(latest.height < pair.height && pair.height < inserted.height)
    #expect(pair.id != inserted.id)
    let full = (0..<Limits.habitHistory).map { run4451(UInt64($0)) }
    let before = try render(full, habitID: id)
    let evicted = try render([zero] + full.dropLast(), habitID: id)
    #expect(before.id != evicted.id)
    let other = try render(full, habitID: BastionID.make())
    #expect(before.id != other.id)
    let same = try render(full, habitID: id)
    #expect(before.id == same.id)
}
