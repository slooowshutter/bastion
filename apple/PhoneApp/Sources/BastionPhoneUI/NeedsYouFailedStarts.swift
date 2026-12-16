import Foundation

/// The Needs You tab stays mounted behind other tabs and sheets. Only this
/// visible visit may inspect a failed start or confirm its checked retry.
@MainActor
struct NeedsYouFailedStarts {
    let controls: PhoneAgentControls
    private let home: PhoneHomeValues
    private let available: @MainActor () -> Bool
    private let inspect: @MainActor (PhoneAgentDetails.Target) -> Void

    init?(home: PhoneHomeValues, controls: PhoneAgentControls, answers: NeedsYouAnswers,
          available: @escaping @MainActor () -> Bool, inspect: @escaping @MainActor (PhoneAgentDetails.Target) -> Void) {
        guard let visit = answers.listVisit, available() else { return nil }
        self.controls = controls
        self.home = home
        self.available = { answers.listVisit == visit && available() }
        self.inspect = inspect
    }

    var starts: [PhoneHomeFailedStart] {
        guard available() else { return [] }
        return PhoneHomeFailedStart.visible(in: home, details: controls.details(in: home),
                                            controls: controls, available: true)
    }

    func current(_ start: PhoneHomeFailedStart) -> Bool {
        guard !Task.isCancelled, available(), controls.status(start.turn) == nil,
              controls.currentDashboardRow(start.agent.row, in: home),
              let agent = controls.details(in: home).current(start.id),
              agent.target.start != nil, let live = controls.action(agent) else { return false }
        return live.turn == start.turn && live.turn.retry != nil
    }

    func open(_ agent: PhoneAgentDetails.Agent) {
        guard let start = starts.first(where: { $0.id == agent.target }), current(start) else { return }
        inspect(start.id)
    }
}
