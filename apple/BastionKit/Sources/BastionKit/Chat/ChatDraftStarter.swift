/// Editable starters for an empty workspace chat. Selecting one only prepares a draft.
public enum ChatDraftStarter: String, CaseIterable, Sendable {
    case review, tests, explain

    public var label: String {
        switch self {
        case .review: "Review the changes"
        case .tests: "Run the tests"
        case .explain: "Explain this branch"
        }
    }

    public var symbol: String {
        switch self {
        case .review: "doc.text.magnifyingglass"
        case .tests: "flask"
        case .explain: "book"
        }
    }

    public var prompt: String {
        switch self {
        case .review: "Review the diff before I open the PR. Only real bugs."
        case .tests: "Run the tests and tell me what fails."
        case .explain: "Explain what this branch changes, in a few lines."
        }
    }
}
