import SwiftUI
import Testing
@testable import BastionKit

// Only a visible button changes the rendered height when its style grows.
private struct BriefButtonStyle: ButtonStyle {
    let height: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.frame(height: height)
    }
}

@MainActor private func measureBrief(
    _ note: String, width: CGFloat, type: DynamicTypeSize = .large, font: Font = .body, expanded: Bool = false
) throws -> (height: Int, toggle: Bool) {
    @MainActor func render(_ buttonHeight: CGFloat) throws -> Int {
        let view = HabitBrief(note: note, expanded: expanded)
            .font(font)
            .dynamicTypeSize(type)
            .buttonStyle(BriefButtonStyle(height: buttonHeight))
            .frame(width: width)
        return try #require(ImageRenderer(content: view).cgImage).height
    }
    let height = try render(48)
    let taller = try render(88)
    return (height, taller > height)
}

@Test @MainActor func a4651_emptyShortAndExactLineBoundaryLeaveNoToggle() throws {
    let empty = try measureBrief("", width: 320)
    let short = try measureBrief("**Check**   the counts", width: 320)
    let lines = Array(repeating: "line", count: Limits.habitBriefLines).joined(separator: "\n")
    let exact = try measureBrief(lines, width: 320)
    #expect(!empty.toggle && !short.toggle && !exact.toggle)
    #expect(empty.height > 0 && short.height > empty.height && exact.height > short.height)

    let longer = lines + "\nextra"
    let collapsed = try measureBrief(longer, width: 320)
    let expanded = try measureBrief(longer, width: 320, expanded: true)
    #expect(collapsed.toggle && expanded.toggle)
    #expect(collapsed.height > exact.height && expanded.height > collapsed.height)
}

@Test @MainActor func a4651_longWordReflowsAtTheAvailableWidthAndCurrentFont() throws {
    let word = String(repeating: "M", count: 96)
    for type in [DynamicTypeSize.large, .accessibility3] {
        let narrow = try measureBrief(word, width: 120, type: type)
        let wide = try measureBrief(word, width: 1_024, type: type)
        let widerAfterExpanding = try measureBrief(word, width: 1_024, type: type, expanded: true)
        #expect(narrow.toggle && !wide.toggle && !widerAfterExpanding.toggle)
        #expect(wide.height == widerAfterExpanding.height)
    }
    let smallFont = try measureBrief(word, width: 280, font: .system(size: 12))
    let largeFont = try measureBrief(word, width: 280, font: .system(size: 36))
    #expect(!smallFont.toggle && largeFont.toggle)
}

@Test @MainActor func a4651_savedRevisionAndHabitIdentityOwnTheExpansion() throws {
    var habit = BNHabit()
    habit.task.name = "Weekly activity"
    habit.task.habitID = BastionID.make()
    habit.task.note = String(repeating: "Weekly review ", count: 80)
    habit.createdMs = Limits.habitEpochMs
    var revision = BastionID.make()
    @MainActor func render(_ checked: UInt64) throws -> HabitBoardDetail.BriefID {
        let detail = HabitBoardDetail(row: HabitRow(habit: habit, project: nil), checked: checked, revision: revision) { _ in
            Issue.record("Reading the brief must not change a habit")
        }
        let view = detail.frame(width: 280).dynamicTypeSize(.accessibility3)
        _ = try #require(ImageRenderer(content: view).cgImage)
        return detail.briefID
    }
    let checked = Limits.habitEpochMs + Limits.habitWeekMs
    let original = try render(checked)
    let refreshed = try render(checked + 1)
    #expect(original == refreshed)
    revision = BastionID.make()
    let saved = try render(checked)
    #expect(original != saved)
    habit.task.habitID = BastionID.make()
    let selected = try render(checked)
    #expect(saved != selected)
    habit.createdMs += 1
    let replaced = try render(checked)
    #expect(selected != replaced)
}

@Test @MainActor func a4651_completionBelongsToAStoredReportEvenWhenCallsFailed() {
    var run = BNHabitRun()
    run.ranMs = Limits.habitEpochMs + Limits.habitWeekMs
    run.fromMs = Limits.habitEpochMs
    run.toMs = run.ranMs
    run.calls = 1
    run.failedCalls = 1
    for manual in [true, false] {
        run.manual = manual
        #expect(HabitBoardDetail.completedSummary(run) == "\(HabitBoardDetail.summary(run)) · Completed")
    }
}
