import Testing
@testable import BastionKit

private typealias Form = HabitBoardForm

@MainActor
private struct HabitDraftFixture {
    let id = BastionID.make()
    let snapshot = BNHabitBook()
    let project: BNProject

    init() {
        var row = BNProject()
        row.name = "Calendar"
        row.projectID = BastionID.make()
        row.createdMs = Limits.habitEpochMs
        project = row
    }

    func choices(_ projects: [BNProject]) -> [Form.Project] {
        Form.Project.choices(for: id, in: snapshot, projects: projects)
    }

    func review(_ name: String, note: String = "") -> Form.Review {
        let projects = choices([project])
        var words = Form.Words()
        words.name = name
        words.note = note
        return Form.Review(words, choice: projects.first, choices: projects, snapshot: snapshot)
    }
}

@MainActor @Test func a4600_feedbackNamesOnlyTheInvalidFieldsAndKeepsTheRawByteBudget() throws {
    let fixture = HabitDraftFixture()
    let empty = fixture.review("  ")
    #expect(empty.draft == nil && empty.nameIssue == "Give the habit a name.")
    #expect(empty.noteIssue == nil && empty.projectIssue == nil)
    for control in ["\n", "\t", "\u{202e}"] {
        let invalid = fixture.review("Weekly" + control, note: control + "Reminder")
        #expect(invalid.nameIssue?.contains("control") == true)
        #expect(invalid.noteIssue?.contains("control") == true)
        #expect(invalid.draft == nil && invalid.projectIssue == nil)
    }
    let name = String(repeating: "a", count: Limits.nameMaxChars)
    let note = "é" + String(repeating: "a", count: Limits.ideaTextMaxBytes - "é".utf8.count)
    let exact = try #require(fixture.review("  " + name + " ", note: note).draft)
    #expect(exact.name == name && exact.note == note)
    let tooManyScalars = fixture.review(name + "\u{301}")
    #expect(tooManyScalars.draft == nil && tooManyScalars.nameIssue?.contains("\(Limits.nameMaxChars)") == true)
    #expect(tooManyScalars.noteIssue == nil && tooManyScalars.projectIssue == nil)
    let tooManyBytes = fixture.review("Calendar", note: note + " ")
    #expect(tooManyBytes.draft == nil && tooManyBytes.noteIssue?.contains("\(Limits.ideaTextMaxBytes)") == true)
    #expect(tooManyBytes.nameIssue == nil && tooManyBytes.projectIssue == nil)
    #expect(fixture.review("Calendar").draft?.note == "")
}

@MainActor @Test func a4600_reviewReflectsOnlyTheCurrentChoiceAndValidatedWords() throws {
    let fixture = HabitDraftFixture()
    var other = fixture.project
    other.projectID = BastionID.make()
    let choices = fixture.choices([fixture.project, other])
    let project = try #require(choices.first)
    var words = Form.Words()
    words.useWeekly()
    words.note = "  Check the counts  "
    @MainActor func review(_ available: [Form.Project]) -> Form.Review {
        Form.Review(words, choice: project, choices: available, snapshot: fixture.snapshot)
    }
    let original = review(choices)
    #expect(original.draft?.name == "Weekly activity")
    #expect(original.draft?.note == "Check the counts")
    #expect(original.project == project.label && project.label != other.name)
    words.name = "  Team review "
    let edited = review(fixture.choices([other, fixture.project]))
    #expect(edited.draft?.name == "Team review" && edited.draft?.note == original.draft?.note)
    #expect(edited.draft?.projectID == fixture.project.projectID && edited.project == original.project)
    #expect(words.note == "  Check the counts  ")
    let missing = Form.Review(words, choice: nil, choices: choices, snapshot: fixture.snapshot)
    #expect(missing.draft == nil && missing.projectIssue == "Choose a project.")
    let gone = review([])
    #expect(gone.projectIssue?.contains("No project") == true && gone.draft == nil)
    var replacement = fixture.project
    replacement.createdMs += 1
    let changed = review(fixture.choices([replacement, other]))
    #expect(changed.draft == nil && changed.project == nil && changed.projectIssue?.contains("changed") == true)
    #expect(changed.noteIssue == nil && changed.nameIssue == nil)
}
