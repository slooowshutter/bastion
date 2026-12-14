import BastionKit
import SwiftUI

private typealias H = PhoneTheme.Home

enum PhoneProjectLayout: String, CaseIterable {
    case list = "List", gallery = "Gallery", table = "Table", board = "Board", calendar = "Calendar", timeline = "Timeline"
    case dashboard = "Dashboard"

    var symbol: String {
        switch self {
        case .list: "list.bullet"
        case .gallery: "square.grid.2x2"
        case .table: "tablecells"
        case .board: "rectangle.split.3x1"
        case .calendar: "calendar"
        case .timeline: "chart.bar.xaxis"
        case .dashboard: "rectangle.3.group"
        }
    }

    static func stage(_ row: PhoneDrawerRow) -> String {
        row.stage.flatMap(PhoneStageChip.word) ?? "No stage"
    }

    static func columns(_ rows: [PhoneDrawerRow]) -> [(stage: String, rows: [PhoneDrawerRow])] {
        let groups = Dictionary(grouping: rows, by: stage)
        let stages = BNWorkspaceStage.allCases.compactMap(PhoneStageChip.word) + ["No stage"]
        return stages.compactMap { stage in groups[stage].map { (stage, $0) } }
    }
}

struct PhoneProjectLayoutMenu: View {
    @Binding var layout: PhoneProjectLayout
    @Binding var displayedMonth: Date?
    let now: Date

    var body: some View {
        Menu {
            ForEach(PhoneProjectLayout.allCases, id: \.self) { choice in
                Button {
                    layout = choice
                } label: {
                    Label(choice.rawValue, systemImage: layout == choice ? "checkmark" : choice.symbol)
                }
                .accessibilityIdentifier("projects.layout." + choice.rawValue.lowercased())
            }
        } label: {
            HStack {
                Label("Layout", systemImage: layout.symbol)
                Spacer()
                Text(layout.rawValue)
                Image(systemName: "chevron.up.chevron.down").font(.caption)
            }
            .frame(minHeight: PhoneTheme.Metric.tap)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Workspace layout")
        .accessibilityValue(layout.rawValue)
        .accessibilityIdentifier("projects.layout")
        if layout == .calendar {
            PhoneProjectMonth(displayed: $displayedMonth, now: now)
        }
    }
}

struct PhoneProjectRows: View {
    let layout: PhoneProjectLayout
    let rows: [PhoneDrawerRow]
    let details: PhoneAgentDetails
    let displayedMonth: Date?
    let now: Date
    let open: @MainActor (PhoneDrawerRow) -> Void
    let inspect: @MainActor (PhoneAgentDetails.Agent) -> Void
    @ScaledMetric(relativeTo: .body) private var columnWidth = H.continueWidth
    @Environment(\.timeZone) private var zone

    var body: some View {
        switch layout {
        case .list:
            ForEach(rows) { row in workspace(row) { summary(row) } }
        case .dashboard:
            ForEach(rows) { row in
                workspace(row) {
                    VStack(alignment: .leading) {
                        Text(verbatim: row.workspace.name).font(.headline)
                        Text(PhoneProjectLayout.stage(row)).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
        case .gallery:
            LazyVGrid(columns: [GridItem(.adaptive(minimum: PhoneTheme.Metric.tap * 3), spacing: H.gap)], spacing: H.gap) {
                ForEach(rows) { row in card(row) }
            }
        case .table:
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: H.gap) {
                    columns("Workspace", "Stage", "Branch", "Activity")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(rows) { row in
                        Divider()
                        workspace(row) {
                            columns(row.workspace.name, PhoneProjectLayout.stage(row),
                                    row.workspace.branch.isEmpty ? "—" : row.workspace.branch, row.workspace.detail)
                        }
                    }
                }
            }
        case .board:
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: H.gap) {
                    ForEach(PhoneProjectLayout.columns(rows), id: \.stage) { column in
                        VStack(alignment: .leading, spacing: H.gap) {
                            Text("\(column.stage) · \(column.rows.count)").font(.headline).accessibilityAddTraits(.isHeader)
                            ForEach(column.rows) { row in card(row) }
                        }
                        .frame(width: columnWidth, alignment: .leading)
                    }
                }
            }
        case .calendar, .timeline:
            let dates = WorkspaceDates(timeZone: zone, nowMs: UInt64(max(0, now.timeIntervalSince1970 * 1000)), rows: rows)
            if layout == .calendar {
                PhoneProjectCalendar(dates: dates, displayed: displayedMonth) { row in workspace(row) { summary(row) } }
            } else {
                timeline(dates)
            }
        }
    }

    private func columns(_ name: String, _ stage: String, _ branch: String, _ activity: String) -> some View {
        HStack(alignment: .top, spacing: H.gap) {
            Text(verbatim: name).fontWeight(.medium).frame(width: columnWidth, alignment: .leading)
            Text(verbatim: stage).frame(width: columnWidth, alignment: .leading)
            Text(verbatim: branch).frame(width: columnWidth, alignment: .leading)
            Text(verbatim: activity).frame(width: columnWidth, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func card(_ row: PhoneDrawerRow) -> some View {
        workspace(row) {
            VStack(alignment: .leading) {
                if layout != .board {
                    Text(PhoneProjectLayout.stage(row)).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                summary(row)
            }
        }
        .padding(H.gap)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: H.cardRadius))
    }

    func summary(_ row: PhoneDrawerRow) -> some View {
        VStack(alignment: .leading) {
            Text(verbatim: row.workspace.name).font(.headline)
            if !row.workspace.branch.isEmpty { Text(verbatim: row.workspace.branch).font(.subheadline) }
            Text(verbatim: row.workspace.detail).foregroundStyle(.secondary).font(.footnote)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    func workspace<Label: View>(_ row: PhoneDrawerRow, @ViewBuilder label: () -> Label) -> some View {
        PhoneProjectWorkspace(row: row, scope: "project", details: details, open: open, inspect: inspect, label: label())
    }
}

struct PhoneProjectWorkspace<Label: View>: View {
    let row: PhoneDrawerRow
    let scope: String
    let details: PhoneAgentDetails
    let open: @MainActor (PhoneDrawerRow) -> Void
    let inspect: @MainActor (PhoneAgentDetails.Agent) -> Void
    let label: Label

    var body: some View {
        VStack(alignment: .leading) {
            Button { open(row) } label: {
                label.frame(maxWidth: .infinity, minHeight: PhoneTheme.Metric.tap, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(scope + ".workspace." + row.id)
            PhoneAgentDetailButton(agents: details.agents(row), id: scope + "." + row.id, context: row.workspace.name, choose: inspect)
        }
    }
}
