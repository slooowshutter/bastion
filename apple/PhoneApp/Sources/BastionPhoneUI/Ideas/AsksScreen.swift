import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias W = PhoneTheme.Workspaces
private typealias I = PhoneTheme.Ideas
private typealias X = PhoneTheme.X

// Card A1803 (CONTRACTS-18.md 7, the list of 6.4). The third page of the
// Ideas tab: every Build it, from a post of X or an idea, newest first by
// day, with its project, its agent, when, and its state; a tap on a started
// one opens its workspace.

struct AsksScreen: View {
    var sections: [AskSection]
    var note: IdeasNote?
    /// The host does not know Build it yet.
    var olderHost = false
    var open: @MainActor @Sendable (_ askID: String) -> Void = { _ in }
    var refresh: @MainActor @Sendable () async -> Void = {}
    var retries: [String: AskRetryState] = [:]
    var review: (@MainActor @Sendable (String) -> Void)?
    var resend: @MainActor @Sendable (String) async -> Void = { _ in }

    @Environment(\.phoneBuildReceipt) private var owner
    @State private var selected: PhoneAskSource?

    var body: some View {
        let owner = self.owner
        let sources = PhoneAskSource.available(owner)
        VStack(alignment: .leading, spacing: 0) {
            if olderHost {
                line(Self.olderHost)
            } else if let note {
                IdeasNoteLine(text: note.text(.asks), failed: note.isFailure, refresh: refresh)
            }
            if sections.isEmpty, note == nil, !olderHost {
                line(Self.empty)
                    .accessibilityIdentifier("asks.empty")
            }
            ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                WorkspaceGroupHead(title: section.title, count: section.rows.count, first: index == 0)
                ForEach(Array(section.rows.enumerated()), id: \.element.id) { place, row in
                    let source = sources[row.id].flatMap { $0.matches(row) ? $0 : nil }
                    let last = place == section.rows.count - 1
                    ask(row)
                        .buttonStyle(PhoneCardRowStyle(first: place == 0, last: last && source == nil, inset: X.askBadge + X.avatarGap))
                        .accessibilityLabel(Text(verbatim: [Self.spoken(row), row.device].filter { !$0.isEmpty }.joined(separator: ", ")))
                        .accessibilityIdentifier("ask.\(row.id)")
                    if let source {
                        Button { [$selected] in
                            guard $selected.wrappedValue == nil else { return }
                            guard source.current(owner) else { return }
                            $selected.wrappedValue = source
                        } label: {
                            Label("Open source", systemImage: row.fromPost ? "bookmark" : "lightbulb")
                                .phoneFont(W.detailSize, .medium)
                                .foregroundStyle(C.accent)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, minHeight: PhoneTheme.Metric.tap, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PhoneCardRowStyle(first: false, last: last, inset: X.askBadge + X.avatarGap))
                        .accessibilityLabel(Text(verbatim: "Open source, " + row.title))
                        .accessibilityIdentifier("ask.source." + row.id)
                    }
                }
            }
            // Opening Asks refreshes the list. Even identical rows need new
            // actions when their visit or list snapshot changes.
            .id(sources.first?.value.revision)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ideas.asks")
        .sheet(item: $selected) { source in
            if selected == source, source.current(owner) {
                PhoneAskSourceSheet(source: source) { selected = nil }
            }
        }
        .onChange(of: selected.map { sources[$0.id] != $0 }) { _, expired in
            if expired == true { selected = nil }
        }
    }

    @ViewBuilder private func ask(_ row: AskRow) -> some View {
        if case .failed = row.state, let review, !olderHost {
            let retry = retries[row.id]
            let title = retry?.actionTitle ?? "Try again"
            Button {
                if case .unconfirmed = retry {
                    Task { await resend(row.id) }
                } else {
                    review(row.id)
                }
            } label: {
                AskRowView(row: row, feedback: retry?.feedback, action: title)
            }
            .disabled(title.isEmpty)
            .accessibilityValue([retry?.feedback, title].compactMap { $0 }.joined(separator: " "))
            .accessibilityHint((retry?.canReview ?? true) ? "Review and start a new build" : "")
        } else {
            Button { open(row.id) } label: { AskRowView(row: row) }
                .disabled(!row.opens)
                .accessibilityHint(row.opens ? "Opens the chat for this build" : "")
        }
    }

    private func line(_ text: String) -> some View {
        Text(text)
            .phoneFont(I.stepSize, lineHeight: I.stepLine)
            .foregroundStyle(C.mute)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, PhoneTheme.Metric.side)
            .padding(.top, W.groupTopFirst)
    }

    static let olderHost = "Your Mac runs an older Bastion. Update it to use Build it and Asks."
    static let empty = "Each Build it shows here: where it came from, your note, and the workspace it became. Open a post or an idea and tap Build it."

    nonisolated static func spoken(_ row: AskRow) -> String {
        [row.fromPost ? "From a post on X" : "From an idea", row.title, "in \(row.project)", "with \(row.agent)", row.age, row.state.text,
         row.note.isEmpty ? "" : "note: \(row.note)"]
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// One ask: where it came from and when, the project and the agent, the note,
/// and what it became.
struct AskRowView: View {
    var row: AskRow
    var feedback: String?
    var action = ""

    var body: some View {
        HStack(alignment: .top, spacing: X.avatarGap) {
            badge
            VStack(alignment: .leading, spacing: W.rowLineGap) {
                HStack(alignment: .firstTextBaseline, spacing: W.detailGap) {
                    Text(verbatim: row.title)
                        .phoneFont(W.nameSize - 1, .medium)
                        .foregroundStyle(C.text)
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Text(row.age)
                        .phoneFont(W.ageSize)
                        .foregroundStyle(C.mute)
                        .lineLimit(1)
                        .fixedSize()
                }
                (Text(Image(systemName: "folder")).foregroundColor(C.mute) + Text(verbatim: " \(row.project)").foregroundColor(C.soft)
                    + Text("  ·  ").foregroundColor(C.faint) + Text(verbatim: row.agent).foregroundColor(C.soft)
                    + Text(verbatim: row.device.isEmpty ? "" : "  ·  ").foregroundColor(C.faint)
                    + Text(verbatim: row.device).foregroundColor(C.mute))
                    .phoneFont(W.detailSize)
                    .fixedSize(horizontal: false, vertical: true)
                if !row.note.isEmpty {
                    Text(verbatim: "“\(row.note.split(whereSeparator: \.isNewline).joined(separator: " "))”")
                        .phoneFont(W.detailSize)
                        .foregroundStyle(C.body)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                state
                    .padding(.top, 2)
                if let feedback {
                    Text(verbatim: feedback)
                        .phoneFont(W.detailSize)
                        .foregroundStyle(C.soft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !action.isEmpty {
                    Label(action, systemImage: "arrow.clockwise")
                        .phoneFont(W.detailSize, .medium)
                        .foregroundStyle(C.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, W.rowVertical)
        .frame(maxWidth: .infinity, minHeight: W.rowMinHeight, alignment: .leading)
    }

    private var badge: some View {
        Group {
            if row.fromPost {
                Circle().fill(SwiftUI.Color.black)
                    .overlay(XLogo().mark(.white).frame(width: X.askIcon, height: X.askIcon))
            } else {
                Circle().fill(C.raised)
                    .overlay(Image(systemName: "lightbulb.fill").phoneFont(X.askIcon).foregroundStyle(C.accent))
            }
        }
        .overlay(Circle().strokeBorder(C.line, lineWidth: PhoneTheme.Metric.hairline))
        .frame(width: X.askBadge, height: X.askBadge)
        .accessibilityHidden(true)
    }

    /// "Starting…" with a pulsing dot, the workspace with a chevron, or the
    /// failure in red.
    private var state: some View {
        HStack(alignment: .center, spacing: X.stateGap) {
            switch row.state {
            case .starting:
                PhoneDot(color: C.amber, size: X.stateDot, pulses: true)
                Text(row.state.text)
                    .phoneFont(W.detailSize, .medium)
                    .foregroundStyle(C.amber)
            case .started:
                PhoneDot(color: C.add, size: X.stateDot)
                Text(row.state.text)
                    .phoneFont(W.detailSize, .medium)
                    .foregroundStyle(C.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if row.opens {
                    Image(systemName: "chevron.right")
                        .phoneFont(PhoneTheme.Talks.chevron, .semibold)
                        .foregroundStyle(C.faint)
                }
            case .failed:
                PhoneDot(color: C.del, size: X.stateDot)
                Text(row.state.text)
                    .phoneFont(W.detailSize)
                    .foregroundStyle(C.del)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityIdentifier("ask.\(row.id).state")
    }
}
