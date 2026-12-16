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
        case merge = "Ready to merge"
        case proposal = "Ready for PR"
        case review = "Waiting on review"
    }

    struct Item: Identifiable, Equatable, Sendable {
        let kind: Kind
        let key: String
        let title: String
        let detail: String
        var test: NeedsYouTest?
        var chief: NeedsYouChief?

        var id: String { kind.rawValue + "/" + key }
    }

    // CONTRACTS-22.md 7.2, the Overview's short list.
    private static let limit = 4
    let items: [Item]
    let additional: [Item]
    let counts: [NeedsYouFilter.Kind: Int]
    let stale: Bool
    let asks: [PhoneChatRef: NeedsYouAsk]
    var total: Int { counts[.all, default: 0] }
    var more: Int { additional.count }

    init(_ queue: NeedsYouValues, machines: [PhoneMachineRow], attention: [PhoneHomeNeedsChat] = []) {
        var needs = queue
        var seen = Set<PhoneChatRef>()
        var ambiguous = Set<PhoneChatRef>()
        needs.asks = queue.asks.filter {
            let ref = PhoneChatRef(recordID: $0.recordID, chatID: $0.chatID)
            if seen.insert(ref).inserted { return true }
            ambiguous.insert(ref)
            return false
        }
        counts = NeedsYouFilter().apply(to: needs).counts
        stale = needs.stale || machines.contains { $0.link != .connected }
        let many = needs.manyMachines || machines.count > 1

        func context(_ workspace: String, _ machine: PhoneMachine, _ detail: String = "") -> String {
            [workspace, many || workspace.isEmpty ? machine.name : "", detail].filter { !$0.isEmpty }.joined(separator: " · ")
        }

        // Each list already filters out answered or hidden items and keeps its oldest first.
        var rows: [Item] = []
        let questions = Dictionary(grouping: needs.chief, by: \.id)
        for chief in needs.chief {
            let place = chief.place(manyMachines: many)
            rows.append(Item(kind: .chief, key: chief.id, title: chief.title, detail: place.isEmpty ? chief.machine.name : place,
                             chief: chief.checked && chief.item.kind == .question && questions[chief.id]?.count == 1 ? chief : nil))
        }
        let direct = attention.filter { $0.status != .failed }
        var shown: [PhoneChatRef: NeedsYouAsk] = [:]
        for ask in needs.asks {
            let ref = PhoneChatRef(recordID: ask.recordID, chatID: ask.chatID)
            if let card = direct.first(where: { $0.ref == ref && $0.id.workspaceID == ask.workspaceID }),
               card.row.workspace.name == ask.workspace {
                if !ambiguous.contains(ref) { shown[ref] = ask }
                continue
            }
            rows.append(Item(
                kind: .stopped, key: ask.id, title: ask.chat.isEmpty ? ask.line : ask.chat,
                detail: context(ask.workspace, ask.machine, ask.chat.isEmpty ? "" : ask.line)))
        }
        asks = shown
        let tests = Dictionary(grouping: needs.tests, by: \.id)
        for test in needs.tests {
            rows.append(Item(kind: .test, key: test.id, title: test.title, detail: context(test.workspace, test.machine),
                             test: tests[test.id]?.count == 1 ? test : nil))
        }
        for setup in needs.setups {
            rows.append(Item(
                kind: .setup, key: setup.id, title: "The setup of \(setup.workspace) failed",
                detail: context(setup.project, setup.machine)))
        }
        for merge in needs.merges {
            let key = PhoneStageChip.key(recordID: merge.id.recordID, workspaceID: merge.id.workspaceID)
            rows.append(Item(kind: .merge, key: key, title: merge.target.name, detail: merge.detail))
        }
        for item in needs.proposals {
            rows.append(Item(kind: .proposal, key: item.row.id, title: item.row.workspace.name, detail: item.detail))
        }
        for item in needs.reviews {
            if let review = item.review {
                rows.append(Item(kind: .review, key: item.row.id, title: item.row.workspace.name,
                                 detail: "PR #\(review.number) · \(review.reason) · \(item.detail)"))
            }
        }
        // The two actionable chats are already visible. Other waits expand as
        // ordinary links to Needs you, without reading any more commands.
        let preview = rows.lazy.filter { direct.isEmpty || $0.kind != .stopped }
        let visible = Array(preview.prefix(max(0, Self.limit - direct.count)))
        items = visible
        let included = Set(visible.map(\.id))
        additional = rows.filter { !included.contains($0.id) }
    }
}

struct PhoneHomeNeedsHeader: View {
    let count: Int
    let counts: [NeedsYouFilter.Kind: Int]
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
        ViewThatFits(in: .horizontal) {
            HStack { tags }.fixedSize()
            VStack(alignment: .leading) { tags }
        }
    }

    @ViewBuilder private var tags: some View {
        ForEach(NeedsYouFilter.Kind.allCases, id: \.self) { kind in
            if kind != .all, let count = counts[kind], count > 0 {
                let tone = kind == .decide ? C.orange : kind == .test ? C.blue : C.accent
                Text("\(count) \(kind.rawValue.lowercased())")
                    .phoneFont(H.detailSize, .medium)
                    .foregroundStyle(tone)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(tone.opacity(0.12), in: Capsule())
                    .accessibilityLabel("\(kind.rawValue), \(count)")
                    .accessibilityIdentifier("home.needsYou.kind." + kind.rawValue.lowercased())
            }
        }
    }
}

struct PhoneHomeNeedsList: View {
    let needs: PhoneHomeNeeds
    var expandInPlace = false
    var interacted: @MainActor () -> Void = {}
    var tests: PhoneHomeTestVisit?
    let open: @MainActor () -> Void
    @State private var expanded = false

    var body: some View {
        let rows = expanded ? needs.items + needs.additional : needs.items
        VStack(spacing: 0) {
            ForEach(rows) { item in
                row(item)
                if let tests, let chief = item.chief {
                    PhoneHomeChief(chief: chief, visit: tests, interacted: interacted) {
                        expanded || needs.items.contains { $0.id == item.id }
                    }
                }
                if let tests, let test = item.test {
                    PhoneHomeTest(test: test, visit: tests, interacted: interacted) {
                        expanded || needs.items.contains { $0.id == item.id }
                    }
                }
                if item.id != rows.last?.id || needs.more > 0 {
                    Rectangle().fill(C.line).frame(height: PhoneTheme.Metric.hairline)
                        .padding(.leading, H.gap * 2 + H.needsSize)
                }
            }
            if needs.more > 0 {
                Button {
                    interacted()
                    if expandInPlace { expanded.toggle() } else { open() }
                } label: {
                    Text(expanded ? "Show fewer" : "\(needs.more) more").phoneFont(H.rowSize, .medium).foregroundStyle(C.accent)
                        .frame(maxWidth: .infinity, minHeight: PhoneTheme.Metric.tap)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityHint(expandInPlace ? (expanded ? "Collapse the list" : "Show the rest here") : "Opens Needs you")
                .accessibilityIdentifier("home.needsYou.more")
            }
        }
        .background(RoundedRectangle(cornerRadius: H.cardRadius, style: .continuous).fill(C.surface))
        .overlay(RoundedRectangle(cornerRadius: H.cardRadius, style: .continuous).stroke(C.line))
        .padding(.top, H.gap)
        .onChange(of: needs.additional.map(\.id)) { expanded = false }
    }

    private func row(_ item: PhoneHomeNeeds.Item) -> some View {
        let mark: (String, Color) = switch item.kind {
        case .chief: ("sparkles", C.accent)
        case .stopped: ("hand.raised.fill", C.orange)
        case .test: ("checklist", C.soft)
        case .setup: ("exclamationmark.triangle", C.del)
        case .merge: ("arrow.triangle.merge", C.blue)
        case .proposal: ("arrow.triangle.pull", C.blue)
        case .review: (PhoneStageChip.symbol(.inReview), PhoneStageChip.color(.inReview))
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
