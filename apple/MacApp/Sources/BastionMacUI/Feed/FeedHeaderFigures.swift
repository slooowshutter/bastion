import BastionKit
import SwiftUI

/// The reports have different scopes. A branch may include older commits,
/// and the only waits this snapshot can time are still open.
struct FeedHeaderFigures: View {
    struct Fact: Equatable {
        let title: String
        let value: String
        let detail: String
        var waiting = false

        var sentence: String { "\(title) \(value) (\(detail))" }
    }

    let layout: WorkspaceFeed.Layout
    let look: DashboardLook
    let facts: [Fact]
    let checkedUsage: Bool

    init(feed: WorkspaceFeed, layout: WorkspaceFeed.Layout, look: DashboardLook,
         usage: WorkspaceTurnReport?, history: BranchHistory?, now: Date) {
        self.layout = layout
        self.look = look
        let totals = usage.flatMap { report in
            report.workspaceID == feed.key.workspaceID && report.fromMs == feed.createdMs ? report.total : nil
        }
        let branch = history.flatMap { $0.request == feed.branch ? $0 : nil }
        checkedUsage = totals != nil
        let worked = Self.turnFacts(totals)
        facts = [
            worked.time, Self.waits(feed.waiting, now: now),
            Self.commits(branch, available: feed.branch != nil), worked.spend,
        ]
    }

    static func turnFacts(_ totals: WorkspaceTurnReport.Figures?) -> (time: Fact, spend: Fact) {
        let time = "Agents worked"
        let usage = "Usage"
        guard let totals, totals.turns > 0 else {
            let note = totals == nil ? "Not checked" : "No turns reported"
            return (Fact(title: time, value: "—", detail: note), Fact(title: usage, value: "—", detail: note))
        }
        let words = FeedFigureLine.values(totals)
        return (Fact(title: time, value: words.time, detail: words.counts),
                Fact(title: usage, value: words.cost, detail: "Tokens " + words.tokens))
    }

    static func commits(_ report: BranchHistory?, available: Bool) -> Fact {
        let title = "Commits"
        guard let report else {
            return Fact(title: title, value: "—", detail: available ? "Not checked" : "Unavailable")
        }
        let count = String(report.commits.count)
        guard !report.cut else { return Fact(title: title, value: count + " shown", detail: "Partial history") }
        if report.commits.isEmpty { return Fact(title: title, value: count, detail: "No change yet") }
        var added: UInt64 = 0, removed: UInt64 = 0
        for commit in report.commits {
            let plus = added.addingReportingOverflow(commit.linesAdded)
            let minus = removed.addingReportingOverflow(commit.linesRemoved)
            guard !plus.overflow, !minus.overflow else {
                return Fact(title: title, value: count, detail: "Line totals unavailable")
            }
            added = plus.partialValue
            removed = minus.partialValue
        }
        return Fact(title: title, value: count, detail: "+\(added) −\(removed)")
    }

    static func waits(_ waiting: [WorkspaceFeed.Event], now: Date) -> Fact {
        let title = "Waits on you"
        let active = waiting.filter { $0.pending && $0.filter == .agents && $0.agent?.status != .failed }
        guard !active.isEmpty else {
            return Fact(title: title, value: "—", detail: waiting.isEmpty ? "Nothing open" : "No open approvals")
        }
        let end = WorkspaceStages.ms(now)
        let starts = active.compactMap { FeedLaneDay.start($0) }.filter { $0 <= end }
        let count = "\(active.count) open"
        guard let first = starts.min() else {
            return Fact(title: title, value: "—", detail: count + " · Time unknown", waiting: true)
        }
        let duration = ChatRows.duration(end - first)
        let partial = starts.count != active.count
        return Fact(title: title, value: partial ? "≥ " + duration : duration,
                    detail: count + (partial ? " · Partial" : " · Oldest"), waiting: true)
    }

    var body: some View {
        presentation
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(verbatim: facts.map(\.sentence).joined(separator: ". ")))
            .accessibilityIdentifier(checkedUsage ? "feed.usage.total" : "feed.figures")
            .help("Agent time adds reported turn durations since this workspace began. Turns can overlap. Waits are current approvals. Commits compare the checked branch with its base.")
    }

    @ViewBuilder private var presentation: some View {
        switch layout {
        case .report:
            Text(verbatim: "In all, " + facts.map(\.sentence).joined(separator: " · ") + ".")
                .font(look.ui(12)).foregroundStyle(look.body)
        case .log, .lanes:
            Text(line).font(look.ui(12))
        case .timeline, .cards, .byChat:
            ViewThatFits(in: .horizontal) {
                columns(count: facts.count).fixedSize(horizontal: true, vertical: true)
                columns(count: 2)
            }
        }
    }

    private var line: AttributedString {
        var line = AttributedString()
        for fact in facts {
            if !line.characters.isEmpty { line += AttributedString("   ·   ") }
            var name = AttributedString(fact.title + " ")
            name.foregroundColor = look.soft
            var value = AttributedString(fact.value)
            value.foregroundColor = fact.waiting ? look.amber : look.strong
            value.font = look.ui(12, .medium)
            var detail = AttributedString("  " + fact.detail)
            detail.foregroundColor = look.body
            line += name + value + detail
        }
        return line
    }

    private func columns(count: Int) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
            ForEach(0..<(facts.count / count), id: \.self) { row in
                GridRow(alignment: .top) {
                    ForEach(0..<count, id: \.self) { index in
                        cell(facts[row * count + index])
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func cell(_ fact: Fact) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: fact.title).font(look.ui(11, .medium)).foregroundStyle(look.soft)
            Text(verbatim: fact.value).font(look.ui(15, .semibold)).foregroundStyle(fact.waiting ? look.amber : look.strong)
            Text(verbatim: fact.detail).font(look.ui(11)).foregroundStyle(look.body)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(layout == .cards ? 10 : 0)
        .background {
            if layout == .cards {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(look.card)
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(look.line))
            }
        }
        .overlay(alignment: .trailing) {
            if layout == .byChat, fact.title != facts.last?.title {
                Rectangle().fill(look.line).frame(width: 1)
            }
        }
    }
}
