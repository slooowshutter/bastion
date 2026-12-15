import BastionKit
import SwiftUI

/// The same failure can be open in Agents and Needs You while its receipt is pending.
struct AgentsSetAsideCall {
    let id = UUID()
    let expected: BNChat
    let host: String
    var waiting = true
    var error: String?
    var unsent = false
    var staleRecord = false

    func matches(_ failure: AtWorkFailure) -> Bool {
        let record = failure.record
        // A definite refusal applies to the submitted record. An uncertain reply
        // still protects the whole turn, even if its title or sequence changes.
        if staleRecord && expected != record { return false }
        return host == failure.machine.welcome && expected.chatID == record.chatID
            && expected.workspaceID == record.workspaceID && expected.createdMs == record.createdMs
            && expected.nativeSessionID == record.nativeSessionID && expected.lastTurn == record.lastTurn
    }

    var status: String {
        if let error { return error }
        return waiting ? "Sending…" : "Waiting for the host to confirm the change…"
    }
}

struct AgentsSetAsideTarget: Equatable {
    let failure: AtWorkFailure
    private let selection: UUID

    @MainActor init?(_ agent: DashboardAgent, in model: DashboardModel, duringDraw: Bool = false) {
        guard !model.isFixture, agent.parentID == nil, !agent.isChief,
              let expected = agent.lastTurn?.eligibleFailure,
              let item = model.state.asks.first(where: { $0.agent == agent }),
              case .failed(_, nil, let buttons) = item.kind, buttons.isEmpty,
              item.offReason == nil, item.follow == nil, model.inboxStarts[agent.chatKey] == nil,
              let failure = AtWorkFailure(agent, in: model, duringDraw: duringDraw), failure.record == expected,
              let chat = model.owner?.chat, chat.sampleState(agent.id) == nil,
              !chat.isBehind(ofChat: agent.id, onHost: agent.hostID) else { return nil }
        let link = AgentsLink.of(model)
        guard link.turnCalls[agent.chatKey]?.waiting != true, link.action(for: agent) == nil else { return nil }
        switch model.page {
        case .agents:
            guard link.chat === chat, link.arming.onScreen, !link.showsChief, link.isPinned(failure.target.shown),
                  link.projectID == nil || link.projectID == agent.project?.id,
                  link.accessCover?.covered != true else { return nil }
            selection = link.accessVisit
        case .needsYou:
            guard duringDraw || model.needsYou.picked == item.id,
                  model.needsYou.projectID == nil || model.needsYou.projectID == agent.project?.id else { return nil }
            selection = model.needsYou.failureVisit
        case .overview:
            guard model.layout() == .classic, model.titleProject == nil,
                  model.inbox.contains(agent) else { return nil }
            selection = model.overviewVisit
        default: return nil
        }
        self.failure = failure
    }

    @MainActor func current(_ agent: DashboardAgent, in model: DashboardModel) -> Bool {
        guard model.activeAtWorkMenu == nil, Self(agent, in: model) == self,
              let (current, drawn, live, _) = model.currentAgent(agent, target: failure.target),
              drawn == agent, live == agent,
              let item = current.asks.first(where: { $0.agent == live }),
              item == model.state.asks.first(where: { $0.agent == drawn }) else { return false }
        return true
    }
}

extension DashboardModel {
    @discardableResult
    func setAsideFailure(_ agent: DashboardAgent, observed: AgentsSetAsideTarget, generation: Int) -> Bool {
        let key = agent.chatKey
        if let prior = setAsideCalls[key], prior.waiting || (!prior.unsent && prior.matches(observed.failure)) {
            return false
        }
        guard observed.current(agent, in: self), let chat = owner?.chat else { return false }
        let expected = observed.failure.record
        let host = observed.failure.machine.welcome
        let operation = AgentsSetAsideCall(expected: expected, host: host)
        setAsideCalls[key] = operation
        let call = chat.enqueue(on: observed.failure.machine.connection, ofHost: agent.hostID, checking: { [weak self] in
            guard let self, self.setAsideCalls[key]?.id == operation.id else { return false }
            return observed.current(agent, in: self)
        }) { connection in
            guard connection.chatActionGeneration == generation else { throw ChatController.Unsent() }
            try await connection.setFailureAside(expected, generation: generation, expectedHostID: host)
        }
        Task { [weak self] in
            var result = operation
            result.waiting = false
            do { try await call.value }
            catch is ChatController.Unsent {
                result.unsent = true
                result.error = "The chat or connection changed. Nothing was sent."
            }
            catch {
                if let rejection = error as? CommandError {
                    result.staleRecord = [.failedPrecondition, .staleEpoch, .notFound].contains(rejection.code)
                }
                result.error = AgentsCall.explanation(error)
            }
            guard let self, self.setAsideCalls[key]?.id == operation.id else { return }
            self.setAsideCalls[key] = result
        }
        return true
    }
}

struct AgentsSetAside: View {
    @ObservedObject var model: DashboardModel
    let agent: DashboardAgent

    private struct Draw: Equatable {
        let target: AgentsSetAsideTarget
        let recheck: UUID?
    }
    @State private var displayed: (draw: Draw, generation: Int)?
    @State private var refused: Draw?

    var body: some View {
        if let target = AgentsSetAsideTarget(agent, in: model, duringDraw: true) {
            let prior = model.setAsideCalls[agent.chatKey]
            let call = prior?.matches(target.failure) == true ? prior : nil
            let draw = Draw(target: target, recheck: call?.unsent == true ? call?.id : nil)
            let blocked = prior?.waiting == true || call?.unsent == false
            let enabled = displayed?.draw == draw && !blocked
            VStack(alignment: .leading, spacing: 6) {
                DashboardSmallButton(title: "Set aside", look: model.look) {
                    guard enabled, let displayed, displayed.draw == draw else { return }
                    refused = model.setAsideFailure(agent, observed: target, generation: displayed.generation) ? nil : draw
                }
                .disabled(!enabled)
                .opacity(enabled ? 1 : 0.5)
                .accessibilityIdentifier("dashboard.agents.setAside")
                .help("Count this turn as done and keep the failure in the chat")
                if let status = call?.status ?? (refused == draw ? "The chat changed. Nothing was sent." : nil) {
                    Text(status)
                        .font(model.look.ui(12.5))
                        .foregroundStyle(call != nil && call?.error == nil ? model.look.muted : model.look.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("dashboard.agents.setAsideStatus")
                }
            }
            .task(id: draw) {
                displayed = nil
                guard let generation = await target.failure.machine.connection.chatActionGeneration,
                      !Task.isCancelled else { return }
                displayed = (draw, generation)
            }
            .onDisappear { displayed = nil }
        }
    }
}
