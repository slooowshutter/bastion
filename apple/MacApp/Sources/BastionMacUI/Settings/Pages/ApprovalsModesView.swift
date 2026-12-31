import BastionKit
import SwiftUI

// Card A1203. The section "Agents ask before they act" of the Approvals page
// (CONTRACTS-12.md 9.8), drawn from `ApprovalModesFeed`: the machine when
// the app knows more than one, then one row for each agent entry of that
// machine with its available modes, then a short explanation.

extension ApprovalsPageRows {
    static let modesHeading = "Agents ask before they act"

    /// The line under the rows, its two terms apart so that the page can set them off.
    static let modesNoteParts: [(term: String, rest: String)] = [
        ("Auto:", " the agent runs commands, edits and tools without asking."),
        ("Ask:", " Bastion shows a card before each one."),
    ]
    static let extendedNoteParts: [(term: String, rest: String)] = [
        ("Auto", " handles routine permissions. Chief still asks before archiving a workspace, pushing a branch or opening or merging a pull request."),
        ("Ask", " shows permission requests."),
        ("Approve all", " skips tool confirmations, including those Chief actions, in every workspace on this machine."),
    ]
    static var modesNote: String { modesNoteParts.map { $0.term + $0.rest }.joined(separator: " ") }

    /// The row of one agent entry of one machine.
    static func mode(_ hostID: String, _ agentID: String) -> String { "approvals.mode.\(hostID).\(agentID)" }
}

/// The section; with `found`, only the rows of those ids, as the results of a search show them.
struct ApprovalModesSection: View {
    let model: SettingsModel
    let tokens: StyleTokens
    @ObservedObject var feed: ApprovalModesFeed
    let found: Set<String>?

    var body: some View {
        let facts = feed.facts
        let rows = facts.rows.filter { found?.contains(ApprovalsPageRows.mode($0.hostID, $0.agentID)) ?? true }
        VStack(alignment: .leading, spacing: 0) {
            if found == nil {
                SettingsHeading(title: ApprovalsPageRows.modesHeading, tokens: tokens, first: true) { EmptyView() }
                if facts.hosts.count > 1, let hostID = facts.hostID {
                    ApprovalsRow(label: "Machine", note: "Its agents, each with its own mode.", tokens: tokens) {
                        MenuField(choices: facts.hosts.map { ThemeChoice(value: $0.id, label: $0.name) }, value: hostID, label: "Machine", tokens: tokens) {
                            feed.chooseHost($0)
                        }
                    }
                }
                ApprovalModesStatus(facts: facts, tokens: tokens)
            }
            // One identity for each machine and agent: a row, and what it sends, never pass to another machine.
            ForEach(rows) { row in
                // In the results of a search, away from the picker, each row says its machine.
                ApprovalModeRowView(row: row, place: found == nil ? nil : "On \(facts.hostName)", canChange: facts.isReady, tokens: tokens) { mode in
                    feed.setMode(mode, agentID: row.agentID, hostID: row.hostID)
                }
                .settingsRow(ApprovalsPageRows.mode(row.hostID, row.agentID), model: model)
            }
            if found == nil {
                let supportsApproveAll = rows.contains { $0.supportsApproveAll && !$0.ownSettings }
                ApprovalModesNote(tokens: tokens, supportsApproveAll: supportsApproveAll)
                if !supportsApproveAll, facts.isReady, rows.contains(where: { !$0.ownSettings }) {
                    ApprovalsQuiet(text: "Update Bastion on \(facts.hostName) to use Approve all.", tokens: tokens)
                }
            }
        }
    }
}

/// What the section says in place of its rows, or over them.
private struct ApprovalModesStatus: View {
    let facts: ApprovalModesFacts
    let tokens: StyleTokens

    var body: some View {
        let name = facts.hostName
        switch facts.status {
        case .noMachine:
            ApprovalsQuiet(text: "No machine yet.", tokens: tokens)
        case .notConnected:
            ApprovalsQuiet(text: "\(name) is not connected: its agents show here once it is.", tokens: tokens)
        case .reading:
            HStack(spacing: ApprovalModesMetrics.arcSpacing) {
                ApprovalsArc(tokens: tokens)
                Text("Reading the agents of \(name)…").foregroundStyle(AgentsMetrics.mute(tokens)).text(tokens, AgentsMetrics.fieldFont)
            }
            .padding(.vertical, AgentsMetrics.buttonSpacing)
        case .failed(let text):
            AgentsErrorLine(text: text, tokens: tokens).padding(.bottom, AgentsMetrics.buttonSpacing)
        case .shown:
            if facts.rows.isEmpty {
                ApprovalsQuiet(text: "No agent on \(name).", tokens: tokens)
            } else if !facts.isReady {
                ApprovalsQuiet(text: "\(name) is not connected: each agent shows the mode it last had, and changes once it is back.", tokens: tokens)
            }
            if let error = facts.readError {
                AgentsErrorLine(text: error, tokens: tokens).padding(.bottom, AgentsMetrics.buttonSpacing)
            }
        }
    }
}

/// One agent entry, as the page's other rows: its name (and its machine in the results of a search), why the host
/// refused its last change, and the available modes. While the host has not answered, the choice sent shows and takes no
/// other click, with the turning arc and "Saving…" before it.
private struct ApprovalModeRowView: View {
    let row: ApprovalModesFacts.Row
    let place: String?
    let canChange: Bool
    let tokens: StyleTokens
    let change: (BNApprovalMode) -> Void

    var body: some View {
        ApprovalsRow(label: row.name, note: place, error: row.error, tokens: tokens) {
            HStack(spacing: SettingsMetrics.buttonSpacing) {
                if row.isSending {
                    HStack(spacing: ApprovalModesMetrics.arcSpacing) {
                        ApprovalsArc(tokens: tokens)
                        Text("Saving…").foregroundStyle(Color(tokens.soft)).text(tokens, SettingsMetrics.noteFont)
                    }
                    .accessibilityElement(children: .combine)
                }
                if row.ownSettings {
                    // Bastion sets no mode for a plain ACP agent: it asks as its own settings say.
                    Text("Its own settings").foregroundStyle(Color(tokens.soft)).text(tokens, SettingsMetrics.noteFont)
                } else {
                    SegmentedControl(
                        choices: row.supportsApproveAll ? ApprovalModeChoice.allChoices : ApprovalModeChoice.choices,
                        value: ApprovalModeChoice.value(row.mode),
                        label: row.supportsApproveAll ? "\(row.name) approval mode" : "\(row.name): Auto or Ask", tokens: tokens
                    ) { change(ApprovalModeChoice.mode($0)) }
                    .disabled(!canChange || row.isSending)
                    // Dimmed only while its machine is away: the choice being saved stays as clear as the others.
                    .opacity(canChange ? 1 : SettingsMetrics.offAlpha)
                }
            }
            .fixedSize()
        }
    }
}

/// The app's `Working` arc (the list of workspaces, a pull request's checks): a ring of `soft` at
/// `arcTrackAlpha` with a quarter in `soft` that turns once in `arcTurn`, still when the owner asked for less motion.
private struct ApprovalsArc: View {
    let tokens: StyleTokens
    @State private var turned = false

    var body: some View {
        let line = Theme.List.arcLine
        ZStack {
            Circle().stroke(Color(tokens.soft, alpha: Theme.List.arcTrackAlpha), lineWidth: line)
            Circle()
                .trim(from: 0, to: 0.25)
                .stroke(Color(tokens.soft), style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(turned ? 360 : 0))
                .animation(turned ? .linear(duration: Theme.List.arcTurn).repeatForever(autoreverses: false) : nil, value: turned)
        }
        .padding(line / 2)
        .frame(width: Theme.List.arc, height: Theme.List.arc)
        .onAppear { turned = Motion.moves }
        .accessibilityHidden(true)
    }
}

/// "Auto: … Ask: …", each term in the text's color and what it does in the quiet one.
private struct ApprovalModesNote: View {
    let tokens: StyleTokens
    let supportsApproveAll: Bool

    var body: some View {
        (supportsApproveAll ? ApprovalsPageRows.extendedNoteParts : ApprovalsPageRows.modesNoteParts).enumerated()
            .reduce(Text("")) { line, part in
                line + Text(part.offset == 0 ? "" : " ") + Text(part.element.term).foregroundStyle(Color(tokens.text))
                    + Text(part.element.rest).foregroundStyle(Color(tokens.soft))
            }
            .fixedSize(horizontal: false, vertical: true)
            .text(tokens, SettingsMetrics.descriptionFont)
            .padding(.top, ApprovalModesMetrics.noteTop)
    }
}

/// The lengths of the section that the Settings window's own metrics do not hold.
enum ApprovalModesMetrics {
    /// The line under the rows, from the last row.
    static let noteTop: CGFloat = 8
    /// The arc and "Saving…" (`gap-1.5`).
    static let arcSpacing: CGFloat = 6
}
