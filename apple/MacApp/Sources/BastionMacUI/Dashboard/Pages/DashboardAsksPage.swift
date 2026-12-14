import BastionKit
import SwiftUI

// Card A1802 (CONTRACTS-18.md 6.4). The Dashboard's page "Asks": every Build
// it, from a post of X or an idea, newest first, from every connected Mac.
// A table: when, from what (its badge and title; a click opens it on the
// Ideas page), the project, the agent, the note, the device that sent it,
// and what it became: "Starting…", its workspace with what its agent does
// now (a click opens its chat), or why it failed. Narrower than the table,
// each ask is a card of the same words. Read when the page comes forward and
// on Refresh (`X/DashboardAsksData.swift`).

extension DashboardPage {
    static let asks = DashboardPage(id: .asks, title: "Asks") { model in AnyView(DashboardAsksPage(model: model)) }
}

/// The ids that the tests and the pictures find the parts by.
enum DashboardAsksID {
    static let page = "dashboard.page.asks"
    static let table = "asks-table"
    static let empty = "asks-empty"
    static let refresh = "asks.refresh"
    static func row(_ key: DashboardRowKey) -> String { "asks.row.\(key.hostID).\(key.id)" }
    static func source(_ key: DashboardRowKey) -> String { "asks.source.\(key.hostID).\(key.id)" }
    static func became(_ key: DashboardRowKey) -> String { "asks.became.\(key.hostID).\(key.id)" }
}

/// The table's columns, and the width under which each ask is a card.
enum DashboardAsksMetrics {
    static let when: CGFloat = 80
    static let project: CGFloat = 116
    static let agent: CGFloat = 108
    static let device: CGFloat = 104
    static let became: CGFloat = 236
    static let tableFrom: CGFloat = 1040
    static let pad: CGFloat = 16
    static let gap: CGFloat = 14
    /// Of what the fixed columns leave, From takes this share and Note the rest.
    static let fromShare: CGFloat = 0.58

    /// The widths of From and Note in a table `width` wide.
    static func flexible(_ width: CGFloat) -> (from: CGFloat, note: CGFloat) {
        let left = max(0, width - 2 * pad - 6 * gap - when - project - agent - device - became)
        return ((left * fromShare).rounded(.down), left - (left * fromShare).rounded(.down))
    }
}

struct DashboardAsksPage: View {
    @ObservedObject var model: DashboardModel

    var body: some View {
        Group {
            if DashboardCommands.of(model) != nil {
                DashboardAsksBody(model: model, asks: DashboardAsks.of(model))
            } else {
                // No app yet, and not the fixture: nothing made up (card A974).
                DashboardNotConnected(look: model.look)
            }
        }
        .accessibilityIdentifier(DashboardAsksID.page)
    }
}

private struct DashboardAsksBody: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var asks: DashboardAsks

    var body: some View {
        let look = model.look
        let rows = asks.rows
        let notes = asks.lists.notes("asks")
        GeometryReader { proxy in
            let inner = max(0, min(proxy.size.width, DashboardMetrics.column) - 2 * DashboardMetrics.columnInset)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 12) {
                    top(look, count: rows.count)
                    if !notes.isEmpty { DashboardHostNotes(notes: notes, look: look).padding(.horizontal, 4) }
                    if rows.isEmpty {
                        let loading = !asks.lists.asked || asks.lists.isLoading
                        DashboardPaneEmpty(
                            look: look, glyph: "paperplane", title: loading ? DashboardAsksWords.reading : DashboardAsksWords.emptyTitle,
                            text: loading ? "Each connected Mac is asked for the asks it keeps." : DashboardAsksWords.emptyText, isLoading: loading
                        ) {
                            if !loading {
                                DashboardGhostButton(title: "Open Ideas", glyph: "arrow.right", look: look, id: "asks.openIdeas") { model.page = .ideas }
                                    .padding(.top, 16)
                            }
                        }
                        .frame(minHeight: 360)
                        .needsYouSurface(look)
                        .accessibilityIdentifier(DashboardAsksID.empty)
                    } else if inner >= DashboardAsksMetrics.tableFrom {
                        AsksTable(model: model, asks: asks, rows: rows, width: inner)
                    } else {
                        VStack(spacing: 10) {
                            ForEach(rows) { row in AskCard(model: model, asks: asks, row: row) }
                        }
                    }
                }
                .frame(width: inner, alignment: .leading)
                .padding(.top, NeedsYouMetrics.top)
                .padding(.bottom, DashboardMetrics.pageBottom)
                .dashboardColumn()
            }
        }
        .onAppear { asks.refresh() }
        .onChange(of: model.forward) { _, _ in asks.refresh() }
        .onChange(of: model.appGeneration) { _, _ in asks.refresh() }
    }

    private func top(_ look: DashboardLook, count: Int) -> some View {
        HStack(spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    headline(look, count: count)
                    Text(DashboardAsksWords.from).font(look.ui(DashboardMetrics.smallFont)).foregroundStyle(look.soft).lineLimit(1)
                }
                headline(look, count: count)
            }
            Spacer(minLength: 12)
            DashboardRefreshButton(look: look, isLoading: asks.lists.isLoading, id: DashboardAsksID.refresh) { asks.refresh(again: true) }
        }
        .frame(minHeight: 32)
    }

    private func headline(_ look: DashboardLook, count: Int) -> some View {
        let words = !asks.lists.asked || (count == 0 && asks.lists.isLoading) ? DashboardAsksWords.reading
            : count == 0 ? DashboardAsksWords.emptyTitle : DashboardAsksWords.count(count)
        return Text(words).font(look.ui(DashboardMetrics.titleFont - 1, .medium)).foregroundStyle(look.strong).fixedSize()
    }
}

// MARK: - The table

private struct AsksTable: View {
    @ObservedObject var model: DashboardModel
    let asks: DashboardAsks
    let rows: [DashboardAskRow]
    let width: CGFloat

    var body: some View {
        let look = model.look
        let flexible = DashboardAsksMetrics.flexible(width)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: DashboardAsksMetrics.gap) {
                head("When").frame(width: DashboardAsksMetrics.when, alignment: .leading)
                head("From").frame(width: flexible.from, alignment: .leading)
                head("Project").frame(width: DashboardAsksMetrics.project, alignment: .leading)
                head("Agent").frame(width: DashboardAsksMetrics.agent, alignment: .leading)
                head("Note").frame(width: flexible.note, alignment: .leading)
                head("Device").frame(width: DashboardAsksMetrics.device, alignment: .leading)
                head("Became").frame(width: DashboardAsksMetrics.became, alignment: .leading)
            }
            .padding(.horizontal, DashboardAsksMetrics.pad)
            .frame(height: 40)
            ForEach(rows) { row in
                AskRow(model: model, asks: asks, row: row, flexible: flexible)
                    .overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 0.5) }
            }
        }
        .dashboardCard(look)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(DashboardAsksID.table)
    }

    private func head(_ text: String) -> some View {
        Text(text).font(look.ui(12.5)).foregroundStyle(look.soft)
    }

    private var look: DashboardLook { model.look }
}

/// One ask in the table.
private struct AskRow: View {
    @ObservedObject var model: DashboardModel
    let asks: DashboardAsks
    let row: DashboardAskRow
    let flexible: (from: CGFloat, note: CGFloat)
    @State private var hovering = false

    var body: some View {
        let look = model.look
        HStack(alignment: .center, spacing: DashboardAsksMetrics.gap) {
            AskWhen(model: model, row: row).frame(width: DashboardAsksMetrics.when, alignment: .leading)
            AskSource(model: model, asks: asks, row: row).frame(width: flexible.from, alignment: .leading)
            AskProject(asks: asks, row: row, look: look, manyMacs: asks.lists.order.count > 1).frame(width: DashboardAsksMetrics.project, alignment: .leading)
            Text(asks.agent(row)).font(look.ui(13)).foregroundStyle(look.ink).lineLimit(1)
                .frame(width: DashboardAsksMetrics.agent, alignment: .leading)
            AskNote(row: row, look: look, lines: 2).frame(width: flexible.note, alignment: .leading)
            Text(AskWords.device(row)).font(look.ui(13)).foregroundStyle(look.body).lineLimit(1)
                .frame(width: DashboardAsksMetrics.device, alignment: .leading)
            AskBecame(model: model, asks: asks, row: row).frame(width: DashboardAsksMetrics.became, alignment: .leading)
        }
        .padding(.horizontal, DashboardAsksMetrics.pad)
        .frame(minHeight: 50)
        .background(hovering ? look.tint : Color.clear)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(DashboardAsksID.row(row.id))
    }
}

/// One ask as a card, in a narrow tab: what it came from and when, then the project, the agent and the device, the
/// note, and what it became.
private struct AskCard: View {
    @ObservedObject var model: DashboardModel
    let asks: DashboardAsks
    let row: DashboardAskRow

    var body: some View {
        let look = model.look
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 10) {
                AskSource(model: model, asks: asks, row: row)
                Spacer(minLength: 8)
                AskWhen(model: model, row: row).fixedSize()
            }
            HStack(spacing: 6) {
                Text(asks.lists.order.count > 1 ? "\(asks.project(row)) on \(asks.hostName(row.id.hostID))" : asks.project(row))
                    .font(look.ui(12.5)).foregroundStyle(look.ink).lineLimit(1)
                Text("·").foregroundStyle(look.faint)
                Text(asks.agent(row)).font(look.ui(12.5)).foregroundStyle(look.body).lineLimit(1)
                Text("·").foregroundStyle(look.faint)
                Text(AskWords.device(row)).font(look.ui(12.5)).foregroundStyle(look.body).lineLimit(1)
            }
            .font(look.ui(12.5))
            if !row.ask.note.isEmpty { AskNote(row: row, look: look, lines: 3) }
            AskBecame(model: model, asks: asks, row: row)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashboardCard(look)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(DashboardAsksID.row(row.id))
    }
}

// MARK: - The cells

private enum AskWords {
    static func device(_ row: DashboardAskRow) -> String {
        let name = PairSheetModel.shown(row.ask.deviceName)
        return name.isEmpty ? "A device that is gone" : name
    }
}

private struct AskWhen: View {
    @ObservedObject var model: DashboardModel
    let row: DashboardAskRow

    var body: some View {
        let look = model.look
        Text(DashboardDates.short(row.ask.createdMs, in: model))
            .font(look.ui(13)).monospacedDigit().foregroundStyle(look.body).lineLimit(1)
            .help(DashboardDates.long(row.ask.createdMs, in: model))
    }
}

/// What an ask came from: its badge and its title. A click opens it on the Ideas page.
private struct AskSource: View {
    @ObservedObject var model: DashboardModel
    let asks: DashboardAsks
    let row: DashboardAskRow
    @State private var hovering = false

    var body: some View {
        let look = model.look
        let title = PairSheetModel.shown(row.ask.sourceTitle)
        Button {
            asks.openSource(row)
        } label: {
            HStack(spacing: 9) {
                Group {
                    if row.isPost {
                        DashboardXMark(size: 10.5, color: look.strong)
                            .frame(width: 22, height: 22)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(look.wash))
                    } else {
                        DashboardIdeaBadge(look: look, size: 22)
                    }
                }
                Text(title.isEmpty ? (row.isPost ? "A post of X" : "An idea") : title)
                    .font(look.ui(13, .medium)).foregroundStyle(look.strong)
                    .underline(hovering, color: look.muted)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(row.isPost ? "Open this post on the Ideas page" : "Open this idea on the Ideas page")
        .accessibilityIdentifier(DashboardAsksID.source(row.id))
    }
}

private struct AskProject: View {
    let asks: DashboardAsks
    let row: DashboardAskRow
    let look: DashboardLook
    let manyMacs: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(asks.project(row)).font(look.ui(13)).foregroundStyle(look.ink).lineLimit(1)
            if manyMacs { Text(asks.hostName(row.id.hostID)).font(look.ui(11.5)).foregroundStyle(look.muted).lineLimit(1) }
        }
    }
}

private struct AskNote: View {
    let row: DashboardAskRow
    let look: DashboardLook
    var lines = 1

    var body: some View {
        let note = PairSheetModel.shown(row.ask.note.trimmingCharacters(in: .whitespacesAndNewlines))
        Text(note.isEmpty ? DashboardAsksWords.noNote : note)
            .font(look.ui(13)).foregroundStyle(note.isEmpty ? look.faint : look.body)
            .lineLimit(lines).truncationMode(.tail)
            .help(note)
    }
}

/// What an ask became: "Starting…", its workspace and what its agent does (a click opens its chat), or why it failed.
private struct AskBecame: View {
    @ObservedObject var model: DashboardModel
    @ObservedObject var asks: DashboardAsks
    let row: DashboardAskRow
    @State private var hovering = false
    @State private var retryDraft: DashboardBuildDraft?

    var body: some View {
        let look = model.look
        Group {
            switch asks.became(row) {
            case .starting:
                HStack(spacing: 7) {
                    ProgressView().controlSize(.mini).frame(width: 14, height: 14)
                    Text(DashboardAsksWords.startingWord).font(look.ui(13)).foregroundStyle(look.body)
                }
            case .workspace(let name, let stage, let chat):
                let open = asks.openAction(for: row, chat: chat)
                Button { open?() } label: {
                    HStack(spacing: 8) {
                        Text(name).font(look.ui(13, .medium)).foregroundStyle(look.strong).lineLimit(1)
                            .underline(hovering && open != nil, color: look.muted)
                        if let chat {
                            DashboardBadge(status: chat.status, look: look)
                        } else {
                            Text(stage).font(look.ui(12)).foregroundStyle(look.body)
                                .padding(.horizontal, 7).frame(height: DashboardMetrics.badgeHeight)
                                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(look.wash))
                                .fixedSize()
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(open == nil)
                .onHover { hovering = $0 }
                .help(open == nil ? "\(name): \(stage)" : "Open its chat in \(name)")
            case .gone:
                Text(DashboardAsksWords.gone).font(look.ui(13)).foregroundStyle(look.muted).lineLimit(2)
            case .failed(let why):
                VStack(alignment: .leading, spacing: 4) {
                    Label(DashboardAsksWords.failed(why), systemImage: "exclamationmark.circle")
                        .foregroundStyle(look.red).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        .help(DashboardAsksWords.failed(why))
                    switch asks.retries[row.id] {
                    case .sending:
                        Text("Starting another build…")
                    case .sent:
                        Text("New build added to Asks")
                    case .unconfirmed(_, let reason):
                        Text("No confirmation. " + reason).foregroundStyle(look.amber)
                        Button("Resend same request") { asks.resend(row) }
                    case .stale, nil:
                        if asks.retries[row.id] == .stale {
                            Text("Check the Mac, project and agent. Refresh before retrying.").foregroundStyle(look.amber)
                        }
                        Button("Try again…") { retryDraft = asks.retryDraft(for: row) }
                            .accessibilityIdentifier("ask.retry." + row.ask.askID)
                    }
                }
                .font(look.ui(12.5)).foregroundStyle(look.body).controlSize(.small)
                .padding(.vertical, 6)
                .sheet(item: $retryDraft) { draft in
                    DashboardBuildSheet(look: look, draft: draft, hostName: asks.hostName(draft.source.hostID)) { asks.start($0) }
                }
            }
        }
        .accessibilityIdentifier(DashboardAsksID.became(row.id))
    }
}
