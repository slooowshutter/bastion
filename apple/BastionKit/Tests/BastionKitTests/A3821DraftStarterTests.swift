import Testing
@testable import BastionKit

@Test func a3821_editableStartersUseTheSamePromptsOnBothDevices() {
    let choices = ChatDraftStarter.allCases
    #expect(choices.map(\.label) == ["Review the changes", "Run the tests", "Explain this branch"])
    #expect(choices.map(\.prompt) == [
        "Review the diff before I open the PR. Only real bugs.",
        "Run the tests and tell me what fails.",
        "Explain what this branch changes, in a few lines."
    ])
    #expect(choices.allSatisfy { !$0.symbol.isEmpty })
}
