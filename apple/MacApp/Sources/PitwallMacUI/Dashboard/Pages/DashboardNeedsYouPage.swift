import PitwallKit
import SwiftUI

// Card A959. The Dashboard's page "Needs you" (testing-ui/app/dashboard/pages/needs-you.tsx), from the app's own
// data. On the left, every agent that is stopped on the owner, in the web's order: the ones that ask first, then
// the ones whose last turn failed, each the longest wait first; under them, what was answered from here
// ("Done today"). On the right, the item in front, in the web's block for its kind (`NeedsYouFront.swift`), with
// exactly the buttons of the chat's own card. From 820 wide the two sit side by side, each scrolling; narrower,
// the item goes under the list. Left out, as the app has no data for them: the web's "To test", "To do" and
// "Defaults that stand" (and so its filter of the kinds, the one kind being "Decide"), Chief's mark, "Before it
// asked", and the keys of the list.

extension DashboardPage {
    static let needsYou = DashboardPage(id: .needsYou, title: "Needs you") { model in AnyView(DashboardNeedsYouPage(model: model)) }
}

/// The ids that the tests and the pictures find the parts by (the web's `data-demo`).
enum NeedsYouID {
    static let page = "dashboard.page.needs-you"
    static let list = "needs-you-list"
    static let front = "needs-you-item"
    static let done = "needs-you-done"
    static let empty = "needs-you-empty"
    static func row(_ id: String) -> String { "needs-you.row.\(id)" }
    static func button(_ id: String) -> String { "needs-you.button.\(id)" }
    /// Card A959h. A note of a card (its "Ready in a moment.").
    static func note(_ id: String) -> String { "needs-you.note.\(id)" }
}

/// The page's lengths, each the web's.
enum NeedsYouMetrics {
    /// The two panes side by side from this width of the tab (`@[820px]`).
    static let splitFrom: CGFloat = 820
    /// The list: `clamp(300px, 36%, 400px)`.
    static let listMin: CGFloat = 300
    static let listMax: CGFloat = 400
    static let listShare: CGFloat = 0.36
    static let gap: CGFloat = 12
    static let top: CGFloat = 8
    static let bottom: CGFloat = 12
    /// The item in front: 640 at most, with 20 at each side.
    static let front: CGFloat = 640
    static let frontInset: CGFloat = 20
    static let rowRadius: CGFloat = 8
    static let groupHead: CGFloat = 32
}

struct DashboardNeedsYouPage: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        GeometryReader { proxy in
            let inner = max(0, min(proxy.size.width, DashboardMetrics.column) - 2 * DashboardMetrics.columnInset)
            Group {
                if proxy.size.width >= NeedsYouMetrics.splitFrom {
                    let list = min(NeedsYouMetrics.listMax, max(NeedsYouMetrics.listMin, inner * NeedsYouMetrics.listShare))
                    HStack(alignment: .top, spacing: NeedsYouMetrics.gap) {
                        ScrollView(.vertical) { NeedsYouList(model: model) }
                            .frame(width: list)
                            .frame(maxHeight: .infinity, alignment: .top)
                            .needsYouSurface(model.look)
                        Group {
                            if model.needsYouFront == nil {
                                NeedsYouPane(model: model)
                            } else {
                                NeedsYouScroll(onMove: { model.restartNeedsYouDelays() }, onViewport: { model.noteNeedsYouViewport($0) }) {
                                    NeedsYouPane(model: model)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .needsYouSurface(model.look)
                    }
                    .frame(width: inner)
                    .padding(.top, NeedsYouMetrics.top)
                    .padding(.bottom, NeedsYouMetrics.bottom)
                    .dashboardColumn()
                } else {
                    // A narrow tab: the item under the list, the page scrolling.
                    NeedsYouScroll(onMove: { model.restartNeedsYouDelays() }, onViewport: { model.noteNeedsYouViewport($0) }) {
                        VStack(spacing: NeedsYouMetrics.gap) {
                            NeedsYouList(model: model).needsYouSurface(model.look)
                            NeedsYouPane(model: model).needsYouSurface(model.look)
                        }
                        .frame(width: inner)
                        .padding(.top, NeedsYouMetrics.top)
                        .padding(.bottom, NeedsYouMetrics.bottom)
                        .dashboardColumn()
                    }
                }
            }
        }
        .background(NeedsYouCoverWatch(model: model))
        .accessibilityIdentifier(NeedsYouID.page)
    }
}

extension View {
    /// A pane of the page: raised at 16 percent over the sheet, a ring of the text at 8 percent, the panel's corner.
    func needsYouSurface(_ look: DashboardLook) -> some View {
        background(RoundedRectangle(cornerRadius: look.cardRadius, style: .continuous).fill(DashboardLook.mix(look.tokens.raised, 0.16, look.tokens.sheet)))
            .overlay(RoundedRectangle(cornerRadius: look.cardRadius, style: .continuous).strokeBorder(Color(look.tokens.text, alpha: 0.08), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: look.cardRadius, style: .continuous))
    }
}

/// "One", "Two": the web's numbers in words.
enum NeedsYouWords {
    static let numbers = ["No", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Ten", "Eleven", "Twelve"]

    static func word(_ n: Int) -> String { n >= 0 && n < numbers.count ? numbers[n] : "\(n)" }

    /// The web's `fmt.span`: "a moment", "38 min", "3 h 10 min", "2 days".
    static func span(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int((seconds / 60).rounded()))
        if minutes < 1 { return "a moment" }
        if minutes < 60 { return "\(minutes) min" }
        if minutes < 1440 { return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min" }
        return "\(Int((Double(minutes) / 1440).rounded())) days"
    }

    /// The top of the list: how many agents are stopped, and what else waits.
    /// Card A955d. One rule with the page list, the pill and the status bar: the head counts the agents that need
    /// you, and names the failed ones apart, as the Overview does.
    static func head(waiting: Int, failed: Int) -> (String, String) {
        let rest = failed == 0 ? "Nothing else waits." : "\(word(failed)) \(failed == 1 ? "agent" : "agents") failed."
        if waiting == 0 { return (failed == 0 ? "Nothing waits on you." : "No agent needs you.", failed == 0 ? "What comes up shows here." : rest) }
        return ("\(word(waiting)) \(waiting == 1 ? "agent needs" : "agents need") you.", rest)
    }

    /// The empty state's line: what keeps working.
    static func empty(running: Int) -> String {
        guard running > 0 else { return "What the agents need from you comes here." }
        return "\(word(running)) \(running == 1 ? "agent keeps" : "agents keep") working. What they need from you comes here."
    }
}

extension DashboardModel {
    /// How long an item has waited, in the web's words; `nil` when the app does not know when its chat changed.
    func waited(_ item: NeedsYouItem) -> String? {
        guard let at = item.agent.changedMs else { return nil }
        return NeedsYouWords.span((Double(nowMs) - Double(at)) / 1000)
    }
}

// MARK: - The list

private struct NeedsYouList: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        let look = model.look
        let items = model.needsYouItems
        let front = model.needsYouFront
        // Card A955d: those that need you, then those that failed, each under its own head.
        let waiting = items.filter(\.waits)
        let failed = items.filter { !$0.waits }
        let (head, rest) = NeedsYouWords.head(waiting: waiting.count, failed: failed.count)
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(head).font(look.ui(13, .medium)).foregroundStyle(look.strong)
                Text(rest).font(look.ui(12.5)).foregroundStyle(look.soft)
            }
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 12)
            VStack(alignment: .leading, spacing: 0) {
                if !waiting.isEmpty {
                    GroupHead(title: "Needs you", count: waiting.count, look: look).padding(.top, 6)
                    ForEach(waiting) { item in
                        NeedsYouRow(model: model, item: item, isOn: front?.id == item.id)
                    }
                }
                if !failed.isEmpty {
                    GroupHead(title: "Failed", count: failed.count, look: look).padding(.top, waiting.isEmpty ? 6 : 12)
                    ForEach(failed) { item in
                        NeedsYouRow(model: model, item: item, isOn: front?.id == item.id)
                    }
                }
                let done = model.needsYouDone
                if !done.isEmpty {
                    GroupHead(title: "Done today", count: done.count, look: look).padding(.top, 12)
                    VStack(spacing: 0) {
                        ForEach(done) { done in DoneRow(model: model, done: done) }
                    }
                    .accessibilityIdentifier(NeedsYouID.done)
                }
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier(NeedsYouID.list)
    }
}

private struct GroupHead: View {
    let title: String
    let count: Int
    let look: DashboardLook

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
            Text("\(count)").monospacedDigit().opacity(0.7)
        }
        .font(look.ui(12))
        .foregroundStyle(look.soft)
        .padding(.leading, 10)
        .frame(height: NeedsYouMetrics.groupHead)
    }
}

/// One agent of the list: its mark, what stops it (two lines at most), its workspace and project, and how long it
/// has waited (in amber), or "Later" once set aside.
private struct NeedsYouRow: View {
    @ObservedObject var model: DashboardModel
    let item: NeedsYouItem
    let isOn: Bool
    @State private var hovering = false

    var body: some View {
        let look = model.look
        let later = model.needsYou.later.contains(item.id)
        Button {
            model.pickNeedsYou(item.id)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                DashboardAgentMark(id: item.agent.id, look: look, size: 20).padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(look.ui(13)).foregroundStyle(later ? look.soft : look.strong)
                        .lineLimit(2).lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                    Text([item.agent.name, item.project].filter { !$0.isEmpty }.joined(separator: ", "))
                        .font(look.ui(12)).foregroundStyle(look.soft).lineLimit(1).truncationMode(.tail)
                }
                Spacer(minLength: 8)
                if later {
                    Text("Later").font(look.ui(12)).foregroundStyle(look.soft).padding(.top, 2)
                } else if let waited = model.waited(item) {
                    Text(waited).font(look.ui(12)).monospacedDigit().foregroundStyle(look.amber).padding(.top, 2)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: NeedsYouMetrics.rowRadius, style: .continuous)
                    .fill(isOn ? Color(look.tokens.text, alpha: look.tokens.pressAlpha) : hovering ? look.tint : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityIdentifier(NeedsYouID.row(item.id))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// An item answered from here: its words, then how and when.
private struct DoneRow: View {
    @ObservedObject var model: DashboardModel
    let done: NeedsYouDone

    var body: some View {
        let look = model.look
        HStack(spacing: 10) {
            DashboardGlyph(icon: .check, size: 14, color: look.green)
            VStack(alignment: .leading, spacing: 1) {
                Text(done.title).font(look.ui(12.5)).foregroundStyle(look.soft).lineLimit(1).truncationMode(.tail)
                Text(model.doneWords(done)).font(look.ui(12)).foregroundStyle(look.soft).opacity(0.8).lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .frame(minHeight: 36)
        .help(done.title)
    }
}

// MARK: - The item in front

private struct NeedsYouPane: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        if let item = model.needsYouFront {
            // Card A959b: the item drawn in front is pinned there; a wait that arrives later takes nothing from it.
            NeedsYouFront(model: model, item: item)
                .id(item.id)
                .frame(maxWidth: NeedsYouMetrics.front)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier(NeedsYouID.front)
                .onAppear { model.pinNeedsYou(item.id) }
                .onChange(of: item.id) { _, id in model.pinNeedsYou(id) }
        } else {
            NeedsYouEmpty(model: model)
                .accessibilityIdentifier(NeedsYouID.empty)
        }
    }
}

/// Nothing waits: the web's empty state, bare in the pane.
private struct NeedsYouEmpty: View {
    @ObservedObject var model: DashboardModel

    /// The web's title.
    static let title = "Nothing waits on you"

    var body: some View {
        let look = model.look
        VStack(spacing: 0) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: DashboardMetrics.emptyGlyph - 2, weight: .regular))
                .foregroundStyle(Color(look.tokens.text, alpha: 0.49))
                .frame(width: DashboardMetrics.emptyIcon, height: DashboardMetrics.emptyIcon)
                .background(RoundedRectangle(cornerRadius: DashboardMetrics.emptyIconRadius, style: .continuous).fill(look.wash))
            Text(Self.title).font(look.ui(DashboardMetrics.bodyFont, .medium)).foregroundStyle(look.strong).padding(.top, 16)
            Text(NeedsYouWords.empty(running: model.state.running.count))
                .font(look.ui(DashboardMetrics.bodyFont))
                .foregroundStyle(Color(look.tokens.text, alpha: 0.49))
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .frame(maxWidth: DashboardMetrics.emptyText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .frame(minHeight: 320)
    }
}
