import BastionKit
import SwiftUI

private func commitCount(_ count: Int) -> String {
    "\(count) \(count == 1 ? "commit" : "commits")"
}

extension BNBranchCommit {
    static func feedShortSHA(_ sha: String) -> String { String(sha.prefix(7)) }
    var feedShortSHA: String { Self.feedShortSHA(sha) }

    var feedFiles: String {
        "\(files) \(files == 1 ? "file" : "files")  +\(linesAdded) −\(linesRemoved)"
    }
}

extension WorkspaceFeed {
    func including(_ report: BranchHistory?) -> Self {
        guard let report, report.request == branch, !history.contains(where: \.commit) else { return self }
        var result = self
        for (index, record) in report.commits.enumerated() {
            let detail = "\(record.feedShortSHA) · \(record.feedFiles)"
            result.history.append(Event(id: "commit/\(index)", ms: record.committedMs, filter: .code,
                                        symbol: "diamond.fill", title: record.subject + (record.subjectCut ? "…" : ""),
                                        detail: detail, commit: true, fact: .commit(index: index, sha: record.sha)))
        }
        // Git's order breaks timestamp ties. No association with an agent or workspace update.
        result.history.sort { $0.ms > $1.ms }
        return result
    }
}

extension WorkspaceFeed.Event {
    func checkedCommit(in history: BranchHistory?) -> BNBranchCommit? {
        guard commit, filter == .code, !pending, turn == nil, request == nil, agent == nil, chatID == nil,
              case .commit(let index, let sha) = fact, let history, history.commits.indices.contains(index) else { return nil }
        let record = history.commits[index]
        return record.sha == sha && record.committedMs == ms ? record : nil
    }
}

struct FeedCommitHeader: View {
    let display: FeedCommits.Display
    let look: DashboardLook

    static func summary(_ report: BranchHistory) -> String {
        let count = commitCount(report.commits.count)
        return (report.cut ? "\(count) shown · Partial history" : count) + "\n" + source(report)
    }

    private static func source(_ report: BranchHistory) -> String {
        let base = report.remoteBase ? "origin tracking base" : "local base"
        let name = ToolCallText.safe(report.request.target.baseBranch)
        return "Checked head \(BNBranchCommit.feedShortSHA(report.head)) · \(base) \(BNBranchCommit.feedShortSHA(report.base)) (\(name))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Button(display.report == nil ? "Check commits" : "Refresh commits") { display.check?() }
                    .controlSize(.small).fixedSize()
                    .disabled(display.check == nil)
                    .accessibilityHint("Check the current branch against its local base or tracking ref")
                    .accessibilityIdentifier("feed.commits.check")
                if display.busy {
                    Text("Checking…")
                } else if let report = display.report {
                    Text(verbatim: Self.source(report))
                        .monospacedDigit()
                        .accessibilityLabel(Text(verbatim: Self.summary(report)))
                        .accessibilityIdentifier("feed.commits.summary")
                } else if display.problem == nil {
                    Text("Local branch history")
                }
            }
            if display.report == nil, let problem = display.problem {
                Text(verbatim: problem).foregroundStyle(look.amber)
                    .accessibilityIdentifier("feed.commits.status")
            }
        }
        .font(look.ui(11)).foregroundStyle(look.soft)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct FeedCommitDay: View {
    let day: WorkspaceFeed.Day
    let display: FeedCommits.Display?
    let look: DashboardLook

    var body: some View {
        if day.id != nil, display?.report?.cut == false {
            Text(verbatim: commitCount(day.events.count(where: \.commit)) + " on the checked branch")
                .font(look.ui(11, .medium)).foregroundStyle(look.soft)
                .accessibilityIdentifier("feed.commits.day")
        }
    }
}

@MainActor extension WorkspaceFeed.Event {
    func commitChanges(in display: FeedCommits.Display?) -> (@MainActor () -> Void)? {
        guard commit, filter == .code, !pending, turn == nil, request == nil, agent == nil, chatID == nil,
              display?.report != nil else { return nil }
        return display?.changes
    }
}

struct FeedCommitLink<Label: View>: View {
    let event: WorkspaceFeed.Event
    let calendar: Calendar
    let open: @MainActor () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button(action: open) { label().contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .help("Open current workspace changes")
            .accessibilityLabel(Text(verbatim: "Open current workspace changes, \(event.title)"))
            .accessibilityValue(Text(verbatim: "\(event.detail) · \(event.laneClock(calendar))"))
            .accessibilityIdentifier("feed.changes." + event.id)
    }
}
