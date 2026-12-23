import BastionKit
import SwiftUI

extension WorkspaceFeed {
    @MainActor func withRecent(_ report: RecentWorkspaceActivity?) -> Self {
        guard let report, report.request == recentRequest, !report.entries.isEmpty,
              !history.contains(where: \.observed) else { return self }
        var result = self
        var replacesProgress = false
        for entry in report.entries {
            let id = "recent/" + entry.eventID
            let fact = Event.Fact.observed(entry.kind)
            let event: Event
            switch entry.kind {
            case .stageChanged:
                // A stage publication can also be the snapshot's latest workspace update.
                if entry.atMs == progress?.updatedMs, entry.current == progress?.stage {
                    replacesProgress = true
                }
                event = Event(id: id, ms: entry.atMs, filter: .checks, symbol: "arrow.right",
                              title: "Workspace stage changed",
                              detail: "\(NeedsYouStageWords.name(entry.previous)) → \(NeedsYouStageWords.name(entry.current))", fact: fact)
            case .pushed:
                event = Event(id: id, ms: entry.atMs, filter: .code, symbol: "arrow.up.circle", title: "Branch pushed", fact: fact)
            case .openedRequest:
                event = Event(id: id, ms: entry.atMs, filter: .code, symbol: "arrow.triangle.branch",
                              title: "Opened pull request #\(entry.requestNumber)", fact: fact)
            case .checkPassed:
                event = Event(id: id, ms: entry.atMs, filter: .checks, symbol: "checkmark.circle",
                              title: "Local check passed", detail: "On the Mac · \(BNBranchCommit.feedShortSHA(entry.head))", fact: fact)
            case .unspecified, .UNRECOGNIZED: return self
            }
            result.history.append(event)
        }
        if replacesProgress { result.history.removeAll { $0.id == "progress" } }
        result.history.sort { $0.ms > $1.ms }
        return result
    }
}

struct FeedActivityLabel: ViewModifier {
    let event: WorkspaceFeed.Event
    let calendar: Calendar

    func body(content: Content) -> some View {
        content.accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: event.laneHelp(calendar)))
            .accessibilityIdentifier("feed.recent." + event.id)
    }
}

struct FeedActivityHeader: View {
    let display: FeedRecentActivity.Display
    let look: DashboardLook

    static func summary(_ report: RecentWorkspaceActivity) -> String {
        let count = report.entries.count
        let rows = count == 0 ? "No events reported" : "\(count) recent \(count == 1 ? "event" : "events") reported"
        let limit = report.cut ? "Some events were omitted." : "History may be incomplete."
        return "\(rows) for this workspace since the host started. \(limit)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button("Check recent activity") { display.check?() }
                .controlSize(.small)
                .disabled(display.check == nil)
                .accessibilityHint("Check stage changes, pushes, new pull requests and successful local checks since this host started")
                .accessibilityIdentifier("feed.recent.check")
            if display.busy {
                Text("Checking recent activity…")
            } else if let problem = display.problem {
                Text(verbatim: problem).foregroundStyle(look.amber)
                    .accessibilityIdentifier("feed.recent.status")
            } else if let report = display.report {
                Text(verbatim: Self.summary(report)).monospacedDigit()
                    .accessibilityIdentifier("feed.recent.summary")
            }
        }
        .font(look.ui(11)).foregroundStyle(look.soft)
        .fixedSize(horizontal: false, vertical: true)
    }
}
