import Testing
@testable import BastionKit

@Test func a4432_starterOnlyFillsPristineWords() {
    var words = HabitBoardForm.Words()
    #expect(words.name.isEmpty && words.note.isEmpty)
    words.useWeekly()
    #expect(words.name == "Weekly activity" && words.note.isEmpty)
    words.name = "My report"
    words.note = "Compare last week"
    words.useWeekly()
    #expect(words.name == "My report" && words.note == "Compare last week")
    words.name = ""
    words.note = ""
    words.useWeekly()
    #expect(words.name.isEmpty && words.note.isEmpty)

    var custom = HabitBoardForm.Words()
    custom.note = "Check the totals"
    custom.useWeekly()
    #expect(custom.name.isEmpty && custom.note == "Check the totals")
}

private func project(_ name: String) -> BNProject {
    var project = BNProject()
    project.projectID = BastionID.make()
    project.createdMs = Limits.habitEpochMs
    project.name = name
    return project
}

@Test @MainActor func a4432_distinctProjectLabelsStayWithTheirOriginalDraft() throws {
    let habit = BastionID.make()
    let snapshot = BNHabitBook()
    let projects = [project("Calendar"), project("Calendar"), project("Calendar (1)"), project("Other")]
    let choices = HabitBoardForm.Project.choices(for: habit, in: snapshot, projects: projects)
    #expect(choices.map(\.id) == projects.map(\.projectID))
    #expect(Set(choices.map(\.label)) == ["Calendar (1)", "Calendar (2)", "Calendar (3)", "Other"])
    let reordered = HabitBoardForm.Project.choices(for: habit, in: snapshot, projects: projects.reversed())
    for (choice, source) in zip(choices, projects) {
        #expect(choice.isCurrent(in: reordered))
        var draft = choice.draft
        draft.name = "Weekly activity"
        let request = try #require(HabitBook.request(.create(draft), in: snapshot))
        guard case .create(let saved) = request.action else {
            Issue.record("Expected an explicit create request")
            return
        }
        #expect(saved.projectName == source.name && saved.projectID == source.projectID)
        #expect(saved.habitID == habit && saved.projectCreatedMs == source.createdMs)
    }
}

@Test func a4432_staleAndAmbiguousChoicesDoNotTransfer() throws {
    let habit = BastionID.make()
    let original = project("Café")
    func choices(_ projects: [BNProject]) -> [HabitBoardForm.Project] {
        HabitBoardForm.Project.choices(for: habit, in: BNHabitBook(), projects: projects)
    }
    let selected = try #require(choices([original]).first)
    var renamed = original
    renamed.name = "Cafe\u{301}"
    var replaced = original
    replaced.createdMs += 1
    var chief = original
    chief.chief = true
    for unavailable in [[original, replaced], [original, original], [chief]] {
        #expect(choices(unavailable).isEmpty)
    }
    for changed in [[renamed], [replaced], [project(original.name)], [original, project(original.name)]] {
        #expect(!selected.isCurrent(in: choices(changed)))
    }
    let hidden = choices([project("/private/project"), project("Windows\\Folder"), project("Repo-\(BastionID.make())")])
    #expect(Set(hidden.map(\.label)) == ["Project (1)", "Project (2)", "Project (3)"])
}
