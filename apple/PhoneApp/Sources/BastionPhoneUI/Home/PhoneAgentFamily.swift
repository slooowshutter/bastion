import SwiftUI

struct PhoneAgentFamily {
    typealias Agent = PhoneAgentDetails.Agent

    struct ID: Hashable {
        let target: PhoneAgentDetails.Target
        let model: [UInt8]
        let lineage: [PhoneAgentDetails.Session]
    }

    let id: ID
    let members: [Agent]

    init?(_ target: PhoneAgentDetails.Target, in details: PhoneAgentDetails) {
        guard let selected = details.current(target) else { return nil }
        let team = details.agents(selected.row)
        let byID = Dictionary(grouping: team, by: \.chat.id)
        let rows = PhoneAgentsTreeRow.tree(in: selected.row, matches: team.map(\.chat), folded: [:])
        var path = [Agent]()
        var family = [Agent]()
        var selection: ID?
        for row in rows {
            if row.depth == 0 {
                if selection != nil { break }
                family.removeAll(keepingCapacity: true)
            }
            while path.count > row.depth { path.removeLast() }
            // The browser also shows orphans and cuts cycles for display. A tab requires
            // an uninterrupted chain of exact sessions back to a real root instead.
            guard path.count == row.depth, byID[row.chat.id]?.count == 1,
                  let member = byID[row.chat.id]?.first, member.id == row.id,
                  member.target.parent == path.last?.target.chat,
                  member.chat.parentID.utf8.elementsEqual((path.last?.chat.id ?? "").utf8) else { continue }
            family.append(member)
            path.append(member)
            if member.target == target {
                selection = ID(target: target, model: Array(member.modelID.utf8), lineage: path.map(\.target.chat))
            }
        }
        guard let selection else { return nil }
        id = selection
        members = family
    }

    func neighbor(of focused: PhoneAgentsTreeRow.ID?, key: KeyEquivalent, modifiers: EventModifiers, rtl: Bool) -> Agent? {
        guard modifiers.intersection([.option, .shift, .command, .control]).isEmpty,
              let index = members.firstIndex(where: { $0.id == focused }) else { return nil }
        switch key {
        case .home: return members.first
        case .end: return members.last
        case .leftArrow, .rightArrow, .upArrow, .downArrow:
            let forward = key == .downArrow || key == (rtl ? .leftArrow : .rightArrow)
            let step = forward ? 1 : members.count - 1
            return members[(index + step) % members.count]
        default: return nil
        }
    }
}

struct PhoneAgentFamilyTabs: View {
    let family: PhoneAgentFamily
    let inspect: @MainActor (PhoneAgentDetails.Agent) -> Void
    @Environment(\.layoutDirection) private var layout
    @FocusState private var focused: PhoneAgentsTreeRow.ID?

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                HStack(spacing: PhoneTheme.Home.gap) {
                    ForEach(family.members) { member in
                        let selected = member.target == family.id.target
                        Button { choose(member) } label: {
                            Text(verbatim: member.chat.title)
                                .font(.subheadline.weight(.medium))
                                .lineLimit(2)
                                .frame(maxWidth: PhoneTheme.Home.continueWidth)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, PhoneTheme.Home.gap)
                                .frame(minHeight: PhoneTheme.Metric.tap)
                                .background(selected ? PhoneTheme.Color.accentSoft : PhoneTheme.Color.sunk,
                                            in: RoundedRectangle(cornerRadius: PhoneTheme.Drawer.rowRadius))
                        }
                        .buttonStyle(.plain)
                        .focusable()
                        .focused($focused, equals: member.id)
                        .accessibilityLabel(Text(verbatim: "\(member.chat.title), \(member.chat.agent)"))
                        .accessibilityHint("Shows this agent’s details")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("inspect.family." + member.chat.id)
                        .id(member.id)
                    }
                }
                .padding(.horizontal, PhoneTheme.Home.gap)
            }
            .scrollIndicators(.hidden)
            .onChange(of: family.id.target.id, initial: true) { _, id in reader.scrollTo(id) }
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end]) { key in
                guard let next = family.neighbor(of: focused, key: key.key, modifiers: key.modifiers,
                                                  rtl: layout == .rightToLeft) else { return .ignored }
                choose(next)
                return .handled
            }
        }
    }

    private func choose(_ member: PhoneAgentDetails.Agent) {
        focused = member.id
        if member.target != family.id.target { inspect(member) }
    }
}
