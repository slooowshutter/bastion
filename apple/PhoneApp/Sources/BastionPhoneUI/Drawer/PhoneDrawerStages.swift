import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias D = PhoneTheme.Drawer

enum PhoneDrawerGrouping: Hashable {
    case status, stages, groups
}

extension PhoneDrawerRow {
    func projectStage(in project: PhoneRailProject?, source: PhoneDrawerGroups?) -> BNWorkspaceStage? {
        guard let project, let source, fromSyncedHost, source.current, source == project.source,
              recordID == project.id.record, projectID == project.id.project,
              let stage, PhoneStageChip.word(stage) != nil else { return nil }
        return stage
    }
}

struct PhoneDrawerGroupingPicker: View {
    @Binding var grouping: PhoneDrawerGrouping
    let hasGroups: Bool
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        Group {
            if size >= .xxLarge { picker.pickerStyle(.menu) }
            else { picker.pickerStyle(.segmented) }
        }
        .padding(.horizontal, D.side)
        .padding(.top, D.sectionTop)
        .accessibilityIdentifier("drawer.grouping")
    }

    private var picker: some View {
        let selection = Binding(
            get: { grouping == .groups && !hasGroups ? .status : grouping },
            set: { grouping = $0 })
        return Picker("Group workspaces by", selection: selection) {
            Text("Status").tag(PhoneDrawerGrouping.status)
            Text("Stages").tag(PhoneDrawerGrouping.stages)
            if hasGroups { Text("My groups").tag(PhoneDrawerGrouping.groups) }
        }
    }
}

struct PhoneDrawerStageSection: Identifiable {
    enum ID: Hashable {
        case needsYou, pinned, stage(BNWorkspaceStage), unknown, stale
    }

    let id: ID
    let rows: [PhoneDrawerRow]

    var title: String {
        switch id {
        case .needsYou: "Needs you"
        case .pinned: "Pinned"
        case .stage(let stage): PhoneStageChip.word(stage) ?? "Stage not reported"
        case .unknown: "Stage not reported"
        case .stale: NeedsYouValues.notUpToDate
        }
    }
}

extension PhoneDrawerValues {
    func stages(_ shown: [PhoneDrawerRow]) -> [PhoneDrawerStageSection] {
        typealias ID = PhoneDrawerStageSection.ID
        let current = Set(groupHosts.filter(\.current).map(\.recordID))
        var seen = Set<PhoneGitKey>()
        var sections: [ID: [PhoneDrawerRow]] = [:]
        for row in shown {
            guard seen.insert(PhoneGitKey(recordID: row.recordID, workspaceID: row.workspace.id)).inserted else { continue }
            let id: ID
            if row.workspace.state == .needsYou || row.workspace.state == .failed { id = .needsYou }
            else if pinned.contains(row.id) { id = .pinned }
            else if !current.contains(row.recordID) { id = .stale }
            else if let stage = row.stage, PhoneStageChip.word(stage) != nil { id = .stage(stage) }
            else { id = .unknown }
            sections[id, default: []].append(row)
        }
        let order: [ID] = [.needsYou, .pinned] + PhoneStageChip.pipeline.map(ID.stage)
            + [.stage(.idea), .stage(.closed), .unknown, .stale]
        return order.compactMap { id in
            sections[id].map { PhoneDrawerStageSection(id: id, rows: $0) }
        }
    }
}

struct PhoneDrawerStageHeader: View {
    let section: PhoneDrawerStageSection
    @Binding var expanded: Bool

    private var mark: (icon: String, color: Color) {
        switch section.id {
        case .needsYou: ("bell", C.orange)
        case .pinned: ("pin", C.soft)
        case .stage(let stage): (PhoneStageChip.symbol(stage), PhoneStageChip.color(stage))
        case .unknown: ("questionmark.circle", C.soft)
        case .stale: ("clock", C.soft)
        }
    }

    var body: some View {
        Group {
            if section.id == .stage(.merged) {
                Button { expanded.toggle() } label: {
                    label
                        .frame(minHeight: PhoneTheme.Metric.tap)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PhonePlainStyle())
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            } else {
                label
            }
        }
        .accessibilityLabel("\(section.title), \(section.rows.count)")
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("drawer.stage.\(section.title)")
    }

    private var label: some View {
        HStack(spacing: D.rowInset) {
            Image(systemName: mark.icon).foregroundStyle(mark.color)
            Text(verbatim: section.title)
            Text(verbatim: String(section.rows.count)).monospacedDigit()
            Spacer(minLength: 0)
            if section.id == .stage(.merged) {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
            }
        }
        .phoneFont(D.sectionSize, .medium)
        .foregroundStyle(C.soft)
        .padding(.horizontal, D.sectionSide)
        .padding(.top, D.sectionTop)
        .padding(.bottom, D.sectionBottom)
        .accessibilityElement(children: .combine)
    }
}
