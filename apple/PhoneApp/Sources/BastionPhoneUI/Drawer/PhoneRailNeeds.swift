import SwiftUI

private typealias C = PhoneTheme.Color
private typealias D = PhoneTheme.Drawer
private typealias H = PhoneTheme.Home

/// A compact preview of the same queue as Home. Only the matching visible
/// chats get a short approval check. The complete queue stays one tap away.
struct PhoneRailNeeds: View {
    let values: NeedsYouValues
    let cards: [PhoneHomeNeedsChat]
    let waiting: PhoneHomeNeeds
    let source: LocalNotifier?
    let open: @MainActor () -> Void
    let back: @MainActor () -> Void
    let chat: @MainActor (PhoneHomeNeedsChat) -> Bool
    @State private var response: String?

    var status: String {
        if waiting.stale || source == nil { return NeedsYouValues.notUpToDate }
        if values.isEmpty && cards.isEmpty { return "All clear" }
        return values.summary
    }

    var actionable: Set<PhoneChatRef> {
        guard source != nil else { return [] }
        let byChat = Dictionary(grouping: values.asks) { PhoneChatRef(recordID: $0.recordID, chatID: $0.chatID) }
        var matches = Set<PhoneChatRef>()
        for card in PhoneHomeNeedsChat.shortlist(cards, preview: true) where card.available {
            guard byChat[card.ref]?.count == 1, let ask = waiting.asks[card.ref] else { continue }
            switch card.status {
            case .approval(1) where ask.stoppedAtLimit == nil, .limit where ask.stoppedAtLimit != nil:
                matches.insert(card.ref)
            default: break
            }
        }
        return matches
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: D.rowInset) {
                Button(action: back) {
                    Image(systemName: "chevron.left")
                        .frame(width: PhoneTheme.Metric.tap, height: PhoneTheme.Metric.tap)
                        .contentShape(Rectangle())
                }
                .foregroundStyle(C.soft)
                .accessibilityLabel("Back to project rail")
                .accessibilityIdentifier("rail.back")
                .keyboardShortcut(.cancelAction)
                Text("Needs you")
                    .phoneFont(D.nameSize, .semibold)
                    .foregroundStyle(C.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                Button(action: open) {
                    Text("Open")
                        .phoneFont(D.nameSize, .medium)
                        .foregroundStyle(C.accent)
                        .frame(minWidth: PhoneTheme.Metric.tap, minHeight: PhoneTheme.Metric.tap)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Open Needs you, \(values.count) waiting")
                .accessibilityIdentifier("rail.needs.open")
            }
            .padding(.trailing, D.side)
            .buttonStyle(PhonePlainStyle())
            NeedsYouResponse(response: $response)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: status)
                        .phoneFont(H.detailSize)
                        .foregroundStyle(C.soft)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("rail.needs.status")
                    if !cards.isEmpty {
                        PhoneHomeNeedsChats(
                            cards: cards, asks: waiting.asks, source: source, report: { response = $0 },
                            railActions: actionable, open: chat)
                    }
                    if !waiting.items.isEmpty || waiting.more > 0 {
                        PhoneHomeNeedsList(needs: waiting, open: open)
                    }
                }
                .padding(.horizontal, H.gap)
                .padding(.bottom, D.sectionTop)
            }
            .scrollIndicators(.hidden)
        }
        .accessibilityAction(.escape, back)
    }
}
