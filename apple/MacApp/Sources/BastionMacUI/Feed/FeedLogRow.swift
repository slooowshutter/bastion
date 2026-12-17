import BastionKit
import SwiftUI

/// The compact row separates measured figures from the words used in other Feed views.
struct FeedLogFields {
    let detail: String
    let figure: String?

    @MainActor init(_ event: WorkspaceFeed.Event, commits: BranchHistory?) {
        if let turn = event.turn, event.chatID == turn.chatID, event.ms == turn.endMs {
            detail = turn.feedMeasurements
            figure = turn.costUSD.map(WorkspaceSpend.dollars)
        } else if let commit = event.checkedCommit(in: commits) {
            detail = commit.feedFiles
            figure = commit.feedShortSHA
        } else {
            detail = event.detail
            figure = nil
        }
    }
}

struct FeedLogRow<Trailing: View>: View {
    let event: WorkspaceFeed.Event
    let calendar: Calendar
    let look: DashboardLook
    var commits: BranchHistory?
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        let fields = FeedLogFields(event, commits: commits)
        let clock = event.laneClock(calendar)
        let title = Text(verbatim: event.title).font(look.ui(13, .medium))
        let detail = Text(verbatim: fields.detail).font(look.ui(11)).foregroundStyle(look.soft)
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(verbatim: event.date == nil ? "—" : clock)
                .font(look.mono(11)).monospacedDigit().foregroundStyle(look.soft)
                .fixedSize().frame(minWidth: 59, alignment: .leading)
                .accessibilityLabel(Text(verbatim: clock))
            Image(systemName: event.symbol).font(look.ui(12))
                .foregroundStyle(event.filter == .agents ? look.accent : look.soft)
                .frame(width: 18).accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    title.fixedSize()
                    if !fields.detail.isEmpty { detail.fixedSize() }
                    Spacer(minLength: 0)
                    amount(fields)
                }
                VStack(alignment: .leading, spacing: 2) {
                    title.lineLimit(2).help(event.title)
                    if !fields.detail.isEmpty { detail.fixedSize(horizontal: false, vertical: true) }
                    amount(fields).frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ZStack {
                Color.clear
                trailing()
            }
            .frame(width: 18, height: 20)
        }
    }

    @ViewBuilder private func amount(_ fields: FeedLogFields) -> some View {
        if let value = fields.figure {
            Text(verbatim: value).font(look.mono(11)).foregroundStyle(look.body)
                .fixedSize().accessibilityIdentifier("feed.log.figure." + event.id)
        }
    }
}
