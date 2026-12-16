import SwiftUI

/// Follow the order on screen. Only a visible, verified details button can receive a move.
struct PhoneAgentsKeys {
    typealias Target = PhoneAgentDetails.Target

    enum Move: Equatable {
        case focus(Target)
        case toggle
        case stay
    }

    private let rows: [PhoneAgentsTreeRow]
    private let agents: [PhoneAgentsTreeRow.ID: PhoneAgentDetails.Agent]

    init(_ groups: [PhoneAgentsFilter.Group], filter: PhoneAgentsFilter, details: PhoneAgentDetails) {
        let candidates = Dictionary(grouping: groups.flatMap(\.rows).flatMap { details.agents($0) }, by: \.id)
        let visible = groups.flatMap { filter.visibleAgents($0.agents) }
        let counts = visible.reduce(into: [PhoneAgentsTreeRow.ID: Int]()) { $0[$1.id, default: 0] += 1 }
        var verified: [PhoneAgentsTreeRow.ID: PhoneAgentDetails.Agent] = [:]
        for item in visible where counts[item.id] == 1 && candidates[item.id]?.count == 1 {
            guard let agent = candidates[item.id]?.first, agent.chat.createdMs == item.chat.createdMs,
                  agent.chat.id.utf8.elementsEqual(item.chat.id.utf8),
                  agent.chat.parentID.utf8.elementsEqual(item.chat.parentID.utf8) else { continue }
            verified[item.id] = agent
        }
        agents = verified
        rows = visible.filter { verified[$0.id] != nil }
    }

    func agent(_ item: PhoneAgentsTreeRow) -> PhoneAgentDetails.Agent? {
        agents[item.id]
    }

    func contains(_ target: Target) -> Bool {
        agents[target.id]?.target == target
    }

    func move(from target: Target, key: KeyEquivalent, modifiers: EventModifiers, rtl: Bool) -> Move? {
        guard modifiers.intersection([.command, .option, .control, .shift]).isEmpty, contains(target),
              let index = rows.firstIndex(where: { $0.id == target.id }) else { return nil }
        let item = rows[index]
        switch key {
        case .upArrow, .downArrow:
            let next = index + (key == .downArrow ? 1 : -1)
            guard rows.indices.contains(next), let agent = agent(rows[next]) else { return .stay }
            return .focus(agent.target)
        case .leftArrow, .rightArrow:
            let forward = key == (rtl ? .leftArrow : .rightArrow)
            if item.childCount > 0 && item.folded == forward { return .toggle }
            if forward {
                for child in rows.dropFirst(index + 1).prefix(while: { $0.depth > item.depth }) {
                    if isParent(item, of: child), let member = agent(child) {
                        return .focus(member.target)
                    }
                }
            } else if item.depth > 0, let parent = rows[..<index].last(where: { $0.depth < item.depth }),
                      isParent(parent, of: item), let member = agent(parent) {
                return .focus(member.target)
            }
            return .stay
        default:
            return nil
        }
    }

    private func isParent(_ parent: PhoneAgentsTreeRow, of child: PhoneAgentsTreeRow) -> Bool {
        guard let session = agent(child)?.target.parent else { return false }
        return child.depth == parent.depth + 1 && parent.id.recordID == child.id.recordID
            && parent.id.projectID == child.id.projectID && parent.id.workspaceID == child.id.workspaceID
            && session == agent(parent)?.target.chat && child.chat.parentID.utf8.elementsEqual(parent.chat.id.utf8)
    }
}

extension PhoneAgentsTreeRow {
    var spokenLevel: String {
        let level = "Level \(depth + 1)"
        return childCount == 0 ? level : level + (folded ? ", collapsed" : ", expanded")
    }
}
