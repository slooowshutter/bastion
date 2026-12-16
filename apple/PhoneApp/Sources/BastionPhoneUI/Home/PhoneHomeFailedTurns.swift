import SwiftUI

/// The Home preview keeps the oldest waits and one reason per remaining workspace.
/// A completed failure can be reviewed here only when that preview omits it.
struct PhoneHomeFailedTurns: View {
    let items: [NeedsYouFailedTurns.Item]
    let home: PhoneHomeValues
    let controls: PhoneAgentControls
    let route: PhoneAgentApproval.Route
    let interacted: @MainActor () -> Void
    let inspect: @MainActor (PhoneAgentDetails.Agent) -> Void
    @State private var expanded = false
    @State private var visit = UUID()

    static func hidden(in home: PhoneHomeValues, details: PhoneAgentDetails, model: PhoneModel) -> [NeedsYouFailedTurns.Item] {
        guard !home.attention.isEmpty else { return [] }
        let pairings = Dictionary(grouping: model.hosts, by: { $0.record.firstHostID })
        var shown = Set(home.attention.map(\.ref))
        return NeedsYouFailedTurns.eligible(in: home, details: details, pairings: pairings).filter {
            shown.insert($0.failure.ref).inserted
        }
    }

    var body: some View {
        let displayed = visit
        VStack(spacing: 0) {
            Button {
                guard visit == displayed, route.visible() else { return }
                interacted()
                visit = UUID()
                expanded.toggle()
            } label: {
                HStack(spacing: PhoneTheme.Home.gap) {
                    Text("Review failed turns")
                    Spacer(minLength: 0)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").accessibilityHidden(true)
                }
                .phoneFont(PhoneTheme.Home.rowSize, .medium)
                .foregroundStyle(PhoneTheme.Color.accent)
                .frame(minHeight: PhoneTheme.Metric.tap)
                .contentShape(Rectangle())
            }
            .buttonStyle(PhonePlainStyle())
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("home.failedTurns.toggle")
            if expanded {
                ForEach(items) { item in
                    Divider()
                    Button {
                        guard visit == displayed, expanded,
                              NeedsYouFailedTurns.canOpen(item, in: home, controls: controls, route: route),
                              !PhoneHomeNeedsChat.live(home.rows, model: route.notifier.model)
                                .contains(where: { $0.ref == item.failure.ref }) else { return }
                        collapse()
                        inspect(item.agent)
                    } label: {
                        NeedsYouFailedTurnRow(item: item)
                    }
                    .buttonStyle(PhonePlainStyle())
                    .accessibilityHint("Opens agent details")
                    .accessibilityIdentifier("home.failedTurns.open")
                }
            }
        }
        .onChange(of: items.map(\.id)) { collapse() }
        .onDisappear { collapse() }
    }

    private func collapse() {
        visit = UUID()
        expanded = false
    }
}
