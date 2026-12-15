import BastionKit
import SwiftUI

// Card A1712. "Workspaces by stage", under the list of "Needs you"
// (CONTRACTS-17.md 10.3, `docs/TODO.md` 35.5): Ready to merge, Ready for PR,
// In review, Building and Idea, each with its count, and in each its
// workspaces with their "next" line and who has the ball (the dot and the
// words of 35.3); an Idle one past `IDLE_AMBER_AFTER` in amber. A click opens
// the workspace, at its chat when it has one. Nothing shows before the first
// progress of a workspace comes.

/// The lengths of the section, the list's (`NeedsYouMetrics`) where it has them.
enum NeedsYouStagesMetrics {
    static let headInset: CGFloat = 16
    static let headTop: CGFloat = 16
    static let headBottom: CGFloat = 6
    static let groupGap: CGFloat = 6
    static let rowInsetX: CGFloat = 10
    static let rowInsetY: CGFloat = 7
    static let rowGap: CGFloat = 10
    static let dot: CGFloat = 8
    static let ring: CGFloat = 1.5
    /// The dot in the middle of the name's line.
    static let dotTop: CGFloat = 5
    static let headFont: CGFloat = 13
    static let nameFont: CGFloat = 13
    static let smallFont: CGFloat = 12.5
    static let lineFont: CGFloat = 12
}

/// The section: its head, then each stage that holds a workspace.
struct NeedsYouStages: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var work: NeedsYouWork

    var body: some View {
        let look = model.look
        let groups = work.state.stages
        if !groups.isEmpty {
            let reviews = Dictionary(grouping: OverviewShippingRow.rows(in: model, work: work, on: .needsYou), by: \.id)
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Workspaces by stage").font(look.ui(NeedsYouStagesMetrics.headFont, .medium)).foregroundStyle(look.strong)
                    Text(Self.summary(groups)).font(look.ui(NeedsYouStagesMetrics.smallFont)).foregroundStyle(look.soft)
                }
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, NeedsYouStagesMetrics.headInset)
                .padding(.top, NeedsYouStagesMetrics.headTop)
                .padding(.bottom, NeedsYouStagesMetrics.headBottom)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(groups) { group in
                        NeedsYouGroupHead(title: NeedsYouStageWords.name(group.stage), count: group.rows.count, look: look)
                            .padding(.top, group.id == groups.first?.id ? 0 : NeedsYouStagesMetrics.groupGap)
                        ForEach(group.rows) { row in
                            NeedsYouStageRowView(model: model, work: work, row: row, shipping: reviews[row.id]?.first)
                        }
                    }
                }
                .padding(.horizontal, NeedsYouMetrics.listInset)
                .padding(.bottom, NeedsYouMetrics.bottom)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier(NeedsYouID.stages)
        }
    }

    /// "Eleven workspaces. Five wait on you.": the whole, and how many have the owner's ball.
    static func summary(_ groups: [NeedsYouStageGroup]) -> String {
        let rows = groups.flatMap(\.rows)
        let you = rows.filter { $0.progress.waitsOn == .you }.count
        let all = "\(NeedsYouWords.word(rows.count)) \(rows.count == 1 ? "workspace" : "workspaces")."
        guard you > 0 else { return "\(all) None waits on you." }
        return "\(all) \(NeedsYouWords.word(you)) \(you == 1 ? "waits" : "wait") on you."
    }
}

/// One workspace: who has the ball, its name and its "next" line; a click opens it.
private struct NeedsYouStageRowView: View {
    @ObservedObject var model: DashboardModel
    let work: NeedsYouWork
    let row: NeedsYouStageRow
    let shipping: OverviewShippingRow?
    @State private var hovering = false

    var body: some View {
        let look = model.look
        let progress = row.progress
        let late = NeedsYouStageWords.isLate(progress, nowMs: model.nowMs)
        let waits = NeedsYouStageWords.waits(progress, nowMs: model.nowMs)
        Button {
            work.openWorkspace(row.hostID, row.workspaceID)
        } label: {
            HStack(alignment: .top, spacing: NeedsYouStagesMetrics.rowGap) {
                NeedsYouWaitsDot(waits: progress.waitsOn, late: late, look: look).padding(.top, NeedsYouStagesMetrics.dotTop)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name)
                        .font(look.ui(NeedsYouStagesMetrics.nameFont)).foregroundStyle(look.strong)
                        .lineLimit(1).truncationMode(.tail)
                    Text(progress.next.isEmpty ? "nothing left" : progress.next)
                        .font(look.ui(NeedsYouStagesMetrics.lineFont)).foregroundStyle(late ? look.amber : look.soft)
                        .lineLimit(1).truncationMode(.tail)
                }
                Spacer(minLength: 8)
                if !waits.isEmpty {
                    Text(waits)
                        .font(look.ui(NeedsYouStagesMetrics.lineFont)).monospacedDigit()
                        .foregroundStyle(late || progress.waitsOn == .you ? look.amber : look.soft)
                        .lineLimit(1).padding(.top, 1)
                }
            }
            .padding(.horizontal, NeedsYouStagesMetrics.rowInsetX)
            .padding(.vertical, NeedsYouStagesMetrics.rowInsetY)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: NeedsYouMetrics.rowRadius, style: .continuous).fill(hovering ? look.tint : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(row.project.isEmpty ? "On \(row.hostName)" : "\(row.project), on \(row.hostName)")
        .accessibilityIdentifier(NeedsYouID.stage(row.id))
        if let shipping, shipping.row == row, let title = shipping.title {
            HStack(spacing: NeedsYouStagesMetrics.rowGap) {
                Text(verbatim: shipping.selection.workspace.branch)
                    .font(look.ui(NeedsYouStagesMetrics.lineFont))
                    .foregroundStyle(look.soft)
                    .lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(title) { shipping.open(in: model, work: work) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(look.accent)
                    .fixedSize()
                    .help("Open the workspace to review checks and choose the next step.")
                    .accessibilityLabel("\(title) \(row.name) on \(row.hostName)")
                    .accessibilityIdentifier("needs-you.review.\(row.id)")
            }
            .padding(.leading, NeedsYouStagesMetrics.dot + NeedsYouStagesMetrics.rowGap)
            .padding(.horizontal, NeedsYouStagesMetrics.rowInsetX)
            .padding(.bottom, NeedsYouStagesMetrics.rowInsetY)
        }
    }
}

/// Who has the ball, as the dot of the list says it (`docs/TODO.md` 35.3): a ring while an agent works, amber when the
/// owner has it, quiet for GitHub, red when stopped, a hollow ring when nobody has it (amber once it is late), green
/// when nothing is left.
private struct NeedsYouWaitsDot: View {
    let waits: BNWaitsOn
    let late: Bool
    let look: DashboardLook

    var body: some View {
        let size = NeedsYouStagesMetrics.dot
        Group {
            switch waits {
            case .working: Circle().strokeBorder(look.accent, lineWidth: NeedsYouStagesMetrics.ring)
            case .you: Circle().fill(look.amber)
            case .github: Circle().fill(look.muted)
            case .stopped: Circle().fill(look.red)
            case .idle: Circle().strokeBorder(late ? look.amber : look.faint, lineWidth: NeedsYouStagesMetrics.ring)
            case .nobody: Circle().fill(look.green)
            case .unspecified, .UNRECOGNIZED: Circle().fill(look.faint)
            }
        }
        .frame(width: size, height: size)
    }
}
