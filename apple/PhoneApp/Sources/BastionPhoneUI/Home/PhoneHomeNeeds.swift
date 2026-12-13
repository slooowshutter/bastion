import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home

/// The same ordered lists as Needs you. Only the visible chats need a matching
/// ask. Their commands are read separately while the page is visible.
struct PhoneHomeNeeds: Equatable, Sendable {
    enum Kind: String, Sendable {
        case chief = "From Chief"
        case stopped = "Stops an agent"
        case test = "To test"
        case setup = "Setup failed"
    }

    struct Item: Identifiable, Equatable, Sendable {
        let kind: Kind
        let key: String
        let title: String
        let detail: String

        var id: String { kind.rawValue + "/" + key }
    }

    // CONTRACTS-22.md 7.2, the Overview's short list.
    private static let limit = 4
    let items: [Item]
    let total: Int
    let stale: Bool
    let asks: [PhoneChatRef: NeedsYouAsk]
    var more: Int { total - items.count - asks.count }

    init(_ needs: NeedsYouValues, machines: [PhoneMachineRow], attention: [PhoneHomeNeedsChat] = []) {
        total = needs.count + needs.tests.count + needs.setups.count
        stale = needs.stale || machines.contains { $0.link != .connected }
        let many = needs.manyMachines || machines.count > 1

        func context(_ workspace: String, _ machine: PhoneMachine, _ detail: String = "") -> String {
            [workspace, many || workspace.isEmpty ? machine.name : "", detail].filter { !$0.isEmpty }.joined(separator: " · ")
        }

        // Each list already filters out answered or hidden items and keeps its oldest first.
        var rows: [Item] = []
        for chief in needs.chief.prefix(Self.limit) {
            let place = chief.place(manyMachines: many)
            rows.append(Item(kind: .chief, key: chief.id, title: chief.title, detail: place.isEmpty ? chief.machine.name : place))
        }
        let direct = attention.filter { $0.status != .failed }
        var shown: [PhoneChatRef: NeedsYouAsk] = [:]
        for ask in needs.asks {
            let ref = PhoneChatRef(recordID: ask.recordID, chatID: ask.chatID)
            if let card = direct.first(where: { $0.ref == ref && $0.id.workspaceID == ask.workspaceID }),
               card.row.workspace.name == ask.workspace {
                shown[ref] = ask
            }
            // The other waiting chats remain in All. Keep the compact preview
            // when no chat can be matched to a workspace.
            if !direct.isEmpty { continue }
            guard rows.count < Self.limit else { continue }
            rows.append(Item(
                kind: .stopped, key: ask.id, title: ask.chat.isEmpty ? ask.line : ask.chat,
                detail: context(ask.workspace, ask.machine, ask.chat.isEmpty ? "" : ask.line)))
        }
        asks = shown
        for test in needs.tests.prefix(Self.limit - rows.count) {
            rows.append(Item(kind: .test, key: test.id, title: test.title, detail: context(test.workspace, test.machine)))
        }
        for setup in needs.setups.prefix(Self.limit - rows.count) {
            rows.append(Item(
                kind: .setup, key: setup.id, title: "The setup of \(setup.workspace) failed",
                detail: context(setup.project, setup.machine)))
        }
        items = rows
    }
}

struct PhoneHomeNeedsHeader: View {
    let count: Int
    let open: @MainActor () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                Text("Needs you").phoneFont(H.sectionSize, .semibold).foregroundStyle(C.text)
                Spacer(minLength: 0)
                Text("All \(count)").phoneFont(H.rowSize, .medium).foregroundStyle(C.accent)
                Image(systemName: "chevron.right").phoneFont(13, .semibold).foregroundStyle(C.accent)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: PhoneTheme.Metric.tap)
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel("Open Needs you, \(count) items")
        .accessibilityIdentifier("home.needsYou")
        .padding(.top, H.talkTop)
    }
}

struct PhoneHomeNeedsList: View {
    let needs: PhoneHomeNeeds
    let open: @MainActor () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(needs.items) { item in
                row(item)
                if item.id != needs.items.last?.id || needs.more > 0 {
                    Rectangle().fill(C.line).frame(height: PhoneTheme.Metric.hairline)
                        .padding(.leading, H.gap * 2 + H.needsSize)
                }
            }
            if needs.more > 0 {
                Button(action: open) {
                    Text("\(needs.more) more").phoneFont(H.rowSize, .medium).foregroundStyle(C.accent)
                        .frame(maxWidth: .infinity, minHeight: PhoneTheme.Metric.tap)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityIdentifier("home.needsYou.more")
            }
        }
        .background(RoundedRectangle(cornerRadius: H.cardRadius, style: .continuous).fill(C.surface))
        .overlay(RoundedRectangle(cornerRadius: H.cardRadius, style: .continuous).stroke(C.line))
        .padding(.top, H.gap)
    }

    private func row(_ item: PhoneHomeNeeds.Item) -> some View {
        let mark: (String, Color) = switch item.kind {
        case .chief: ("sparkles", C.accent)
        case .stopped: ("hand.raised.fill", C.orange)
        case .test: ("checklist", C.soft)
        case .setup: ("exclamationmark.triangle", C.del)
        }
        return Button(action: open) {
            HStack(spacing: H.gap) {
                Image(systemName: mark.0).phoneFont(17, .medium).foregroundStyle(mark.1)
                    .frame(width: H.needsSize, height: H.needsSize)
                    .background(Circle().fill(mark.1.opacity(0.12)))
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: item.title).phoneFont(H.rowSize, .medium).foregroundStyle(C.text)
                    Text(verbatim: item.detail).phoneFont(H.detailSize).foregroundStyle(C.soft)
                }
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, H.gap).padding(.vertical, 10)
            .frame(minHeight: H.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(PhonePlainStyle())
        .accessibilityLabel([item.kind.rawValue, item.title, item.detail].joined(separator: ", "))
        .accessibilityHint("Opens Needs you")
        .accessibilityIdentifier("home.needsYou.\(item.id)")
    }
}
