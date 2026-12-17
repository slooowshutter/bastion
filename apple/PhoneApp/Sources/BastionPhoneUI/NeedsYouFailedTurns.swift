import SwiftUI

/// A completed turn has no queued prompt to retry. Its one destination is
/// the agent detail that can review this particular recorded failure.
@MainActor
struct NeedsYouFailedTurns {
    struct Item: Identifiable {
        let agent: PhoneAgentDetails.Agent
        let failure: PhoneAgentSetAside
        var id: PhoneAgentSetAside.ID { failure.id }
    }

    private let controls: PhoneAgentControls
    private let home: PhoneHomeValues
    private let route: PhoneAgentApproval.Route
    private let inspect: @MainActor (PhoneAgentDetails.Target) -> Void

    init?(home: PhoneHomeValues, controls: PhoneAgentControls, answers: NeedsYouAnswers,
          route: PhoneAgentApproval.Route, inspect: @escaping @MainActor (PhoneAgentDetails.Target) -> Void) {
        guard let visit = answers.listVisit, route.visible() else { return nil }
        self.controls = controls
        self.home = home
        self.route = .init(notifier: route.notifier) { answers.listVisit == visit && route.visible() }
        self.inspect = inspect
    }

    var items: [Item] {
        guard route.visible() else { return [] }
        let pairings = Dictionary(grouping: route.notifier.model.hosts, by: { $0.record.firstHostID })
        return Self.eligible(in: home, details: controls.details(in: home), pairings: pairings)
    }

    /// The drawer only reads the current snapshot. It never opens a Needs you visit.
    static func drawerCount(in home: PhoneHomeValues, controls: PhoneAgentControls, hosts: [PhoneHost]) -> Int {
        guard home.waiting?.stale == false else { return 0 }
        let details = controls.details(in: home)
        let pairings = Dictionary(grouping: hosts, by: { $0.record.firstHostID })
        let turns = eligible(in: home, details: details, pairings: pairings)
        var chats = Set(turns.map { $0.failure.ref })
        for start in PhoneHomeFailedStart.visible(in: home, details: details, controls: controls, available: true)
            where pairings[start.id.pairing]?.count == 1 && !start.turn.source.deviceID.isEmpty {
            chats.insert(start.turn.ref)
        }
        return chats.count
    }

    static func eligible(in home: PhoneHomeValues, details: PhoneAgentDetails,
                         pairings: [String?: [PhoneHost]]) -> [Item] {
        return home.rows.flatMap { row in
            details.agents(row).compactMap { agent -> Item? in
                guard let failure = agent.failure, agent.target.start == nil,
                      pairings[agent.target.pairing]?.count == 1, !failure.source.deviceID.isEmpty,
                      failure.workspace.branch.utf8.elementsEqual(row.workspace.branch.utf8),
                      failure.workspace.label.utf8.elementsEqual(row.workspace.name.utf8)
                else { return nil }
                return Item(agent: agent, failure: failure)
            }
        }
    }

    func open(_ item: Item) {
        guard Self.canOpen(item, in: home, controls: controls, route: route) else { return }
        inspect(item.agent.target)
    }

    static func canOpen(_ item: Item, in home: PhoneHomeValues, controls: PhoneAgentControls,
                        route: PhoneAgentApproval.Route) -> Bool {
        let target = item.agent.target
        guard !Task.isCancelled, route.visible(), controls.currentDashboardRow(item.agent.row, in: home) else { return false }
        let details = controls.details(in: home)
        guard let current = details.current(target)?.failure, current.id == item.id,
              current.expected == item.failure.expected, current.workspace == item.failure.workspace,
              current.source == item.failure.source,
              let family = PhoneAgentFamily(target, in: details),
              let access = controls.toolAccess(family.id, in: home, selected: route.visible) else { return false }
        return controls.canSetAside(item.failure, access: access, route: route)
    }
}

struct NeedsYouFailedTurnRow: View {
    let item: NeedsYouFailedTurns.Item

    var body: some View {
        let agent = item.agent
        HStack(spacing: PhoneTheme.Home.gap) {
            VStack(alignment: .leading, spacing: PhoneTheme.Home.gap) {
                Text(verbatim: agent.chat.title)
                    .phoneFont(PhoneTheme.Home.rowSize, .medium)
                    .foregroundStyle(PhoneTheme.Color.text)
                Text(verbatim: "\(agent.row.workspace.name) · \(agent.machine)")
                    .phoneFont(PhoneTheme.Home.detailSize)
                    .foregroundStyle(PhoneTheme.Color.soft)
                Text(verbatim: agent.chat.outcomeLine ?? "Failed")
                    .phoneFont(PhoneTheme.Home.detailSize, .medium)
                    .foregroundStyle(PhoneTheme.Color.del)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").foregroundStyle(PhoneTheme.Color.soft).accessibilityHidden(true)
        }
        .multilineTextAlignment(.leading)
        .frame(minHeight: PhoneTheme.Metric.tap)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
