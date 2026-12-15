import BastionKit
import Foundation

/// This visit owns one possible scroll, never an answer or a selection.
struct NeedsYouNextTest {
    enum State: Equatable, Sendable { case cancel, waiting, reveal }

    /// The viewport is expressed in the test card's coordinates. Its title starts at the top.
    static func titleOutside(_ viewport: CGRect?) -> Bool {
        guard let viewport, !viewport.isEmpty else { return false }
        return viewport.minY > 0 || viewport.maxY <= 0
    }

    let submission: UUID
    let key: NeedsYouAnswerKey
    private let answered: NeedsYouAnswerKey
    private let next: NeedsYouTestTarget
    private let order: [NeedsYouAnswerKey]
    private let filter: NeedsYouFilter

    @MainActor init?(after test: NeedsYouTest, visible: [NeedsYouTest], filter: NeedsYouFilter, answers: NeedsYouAnswers) {
        guard let id = answers.listSubmission(for: test.key), answers.state.sending[test.key] != nil,
              let target = test.target, answers.state.targets[test.key] == target,
              let index = visible.firstIndex(where: { $0.key == test.key && $0.target == target }),
              visible.indices.contains(index + 1) else { return nil }
        let following = visible[index + 1]
        guard following.canAnswer, following.sending == nil, let next = following.target else { return nil }
        submission = id
        key = following.key
        answered = test.key
        self.next = next
        order = visible.map(\.key)
        self.filter = filter
    }

    @MainActor func state(visible: [NeedsYouTest], filter: NeedsYouFilter, answers: NeedsYouAnswers, model: PhoneModel) -> State {
        guard self.filter == filter, answers.listSubmission(for: answered) == submission,
              answers.staleTestReceipt(in: model) == nil,
              let row = visible.first(where: { $0.key == key }), answers.canAnswer(row, model: model),
              let current = row.target else { return .cancel }
        let keys = visible.map(\.key)
        if keys == order { return current == next ? .waiting : .cancel }
        guard keys == order.filter({ $0 != answered }) else { return .cancel }
        if current != next {
            guard key.recordID == answered.recordID, key.workspaceID == answered.workspaceID,
                  current.request.progressUpdatedMs > next.request.progressUpdatedMs,
                  current.sameQuestion(as: next) else { return .cancel }
        }
        guard answers.confirmedTest(in: model) == submission else { return .waiting }
        return answers.state.sending.isEmpty && answers.state.chiefSending.isEmpty ? .reveal : .cancel
    }
}
