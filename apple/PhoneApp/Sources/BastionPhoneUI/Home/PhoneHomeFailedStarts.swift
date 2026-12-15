import SwiftUI

/// A queued first message and the exact observed start failure are required.
struct PhoneHomeFailedStart: Identifiable {
    let agent: PhoneAgentDetails.Agent
    let item: PhoneAgentsTreeRow
    let turn: PhoneAgentTurn
    var id: PhoneAgentDetails.Target { agent.target }

    @MainActor static func visible(in home: PhoneHomeValues, details: PhoneAgentDetails,
                                  controls: PhoneAgentControls?, available: Bool) -> [Self] {
        guard available, let controls else { return [] }
        var seen = Set<PhoneAgentDetails.Target>()
        return home.rows.flatMap { row in
            details.agents(row).compactMap { agent -> Self? in
                guard agent.target.start != nil, seen.insert(agent.target).inserted,
                      let action = controls.action(agent), action.turn.retry != nil else { return nil }
                return Self(agent: agent, item: action.item, turn: action.turn)
            }
        }
    }
}

struct PhoneHomeFailedStarts: View {
    let starts: [PhoneHomeFailedStart]
    let controls: PhoneAgentControls
    var presented: @MainActor (PhoneHomeFailedStart) -> Bool = { _ in true }
    let inspect: @MainActor (PhoneAgentDetails.Agent) -> Void
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(starts) { start in
                Divider()
                Button {
                    if phase == .active, presented(start) { inspect(start.agent) }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: start.item.chat.title)
                                .phoneFont(PhoneTheme.Home.rowSize, .medium)
                                .foregroundStyle(PhoneTheme.Color.text)
                            Text(verbatim: "\(start.turn.workspace) · \(start.agent.machine)")
                                .phoneFont(PhoneTheme.Home.detailSize)
                                .foregroundStyle(PhoneTheme.Color.soft)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").foregroundStyle(PhoneTheme.Color.soft)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(minHeight: PhoneTheme.Metric.tap)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PhonePlainStyle())
                .disabled(phase != .active)
                .accessibilityIdentifier("home.failedStart.open")
                PhoneAgentControl(controls: controls, item: start.item, turn: start.turn,
                                  presented: { presented(start) })
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.failedStarts")
    }
}
