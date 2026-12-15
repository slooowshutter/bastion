import SwiftUI

struct NeedsYouFilter: Equatable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case all = "All"
        case decide = "Decide"
        case test = "Test"
        case `do` = "Do"
    }

    struct Machine: Identifiable, Sendable {
        let id: String
        let label: String
    }

    struct Matches: Sendable {
        let visible: NeedsYouValues
        let machines: [Machine]
        let projects: [NeedsYouProject]
        let counts: [Kind: Int]
        let failedStarts: [PhoneHomeFailedStart]

        let failedTurns: [NeedsYouFailedTurns.Item]

        var isEmpty: Bool { visible.isEmpty && failedStarts.isEmpty && failedTurns.isEmpty }
    }

    var kind = Kind.all
    var recordID: String?
    var projectID: NeedsYouProject.ID?
    var isActive: Bool { kind != .all || recordID != nil || projectID != nil }

    mutating func selectMachine(_ id: String?) {
        recordID = id
        if let id, projectID?.recordID != id { projectID = nil }
    }

    /// Keep every Mac available, then offer the projects on the chosen Mac.
    /// A vanished selection stays empty until the user changes it.
    func apply(to values: NeedsYouValues, failedStarts: [PhoneHomeFailedStart] = [],
               failedTurns: [NeedsYouFailedTurns.Item] = []) -> Matches {
        var names: [String: String] = [:]
        var projects: [NeedsYouProject.ID: PhoneProject] = [:]
        var counts: [Kind: Int] = [:]
        func include(_ id: String, _ workspace: String, _ machine: PhoneMachine, _ category: Kind) -> Bool {
            names[id] = machine.name.isEmpty ? "Mac" : machine.name
            guard recordID == nil || recordID == id else { return false }
            if let project = values.projects[PhoneGitKey(recordID: id, workspaceID: workspace)] {
                let key = NeedsYouProject.ID(recordID: id, projectID: project.projectID)
                projects[key] = project
                guard projectID == nil || projectID == key else { return false }
            } else if projectID != nil { return false }
            counts[.all, default: 0] += 1
            counts[category, default: 0] += 1
            return kind == .all || kind == category
        }

        var visible = values
        visible.chief = values.chief.filter {
            include($0.recordID, $0.opensWorkspace ? $0.item.workspaceID : "", $0.machine, $0.item.kind == .test ? .test : .decide)
        }
        visible.asks = values.asks.filter { include($0.recordID, $0.workspaceID, $0.machine, .decide) }
        visible.tests = values.tests.filter { include($0.recordID, $0.workspaceID, $0.machine, .test) }
        visible.setups = values.setups.filter { include($0.recordID, $0.workspaceID, $0.machine, .do) }
        visible.merges = values.merges.filter { include($0.id.recordID, $0.id.workspaceID, $0.machine, .do) }
        visible.proposals = values.proposals.filter { include($0.id.recordID, $0.id.workspaceID, $0.row.workspace.machine, .do) }
        visible.reviews = values.reviews.filter { include($0.id.recordID, $0.id.workspaceID, $0.row.workspace.machine, .do) }

        // A failure is a decision in this list, never a waiting question or a badge entry.
        func includeFailure(_ row: PhoneDrawerRow) -> Bool {
            if let project = values.projects[PhoneGitKey(recordID: row.recordID, workspaceID: row.workspace.id)] {
                guard project.recordID == row.recordID, project.projectID == row.projectID else { return false }
            }
            return include(row.recordID, row.workspace.id, row.workspace.machine, .decide)
        }
        let starts = failedStarts.filter { includeFailure($0.agent.row) }
        let turns = failedTurns.filter { includeFailure($0.agent.row) }
        if (!failedStarts.isEmpty || !failedTurns.isEmpty) && names.count > 1 { visible.manyMachines = true }

        // Tie-break equal names by record, independent of the order of the items.
        let byName = Dictionary(grouping: names.keys, by: { names[$0, default: "Mac"] })
        let machines = byName.keys.sorted().flatMap { name in
            let ids = byName[name, default: []].sorted()
            return ids.enumerated().map { index, id in
                Machine(id: id, label: ids.count == 1 ? name : "\(name) (\(index + 1))")
            }
        }
        return Matches(visible: visible, machines: machines, projects: NeedsYouProject.options(projects, machines: machines),
                       counts: counts, failedStarts: starts, failedTurns: turns)
    }
}

private typealias C = PhoneTheme.Color
private typealias N = PhoneTheme.NeedsYou
private typealias M = PhoneTheme.Metric

struct NeedsYouFilterBar: View {
    @Binding var filter: NeedsYouFilter
    let matches: NeedsYouFilter.Matches

    var body: some View {
        VStack(spacing: 0) {
            PhoneHairline()
            HStack(spacing: N.buttonGap) {
                let projects = NeedsYouProjectMenu(filter: $filter, projects: matches.projects)
                if matches.machines.count > 1 || filter.recordID != nil {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: N.buttonGap) { projects; machineMenu }.fixedSize()
                        VStack(alignment: .leading, spacing: 0) { projects; machineMenu }
                    }
                } else {
                    projects
                }
                Spacer(minLength: 0)
                if filter.isActive {
                    Button {
                        filter = NeedsYouFilter()
                    } label: {
                        Text("Reset")
                            .phoneFont(N.linkSize, .medium)
                            .foregroundStyle(C.accent)
                            .frame(minWidth: M.tap, minHeight: M.tap)
                            .fixedSize()
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Reset filters")
                    .accessibilityIdentifier("needsYou.filter.reset")
                }
            }
            .padding(.horizontal, M.side)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    ForEach(NeedsYouFilter.Kind.allCases, id: \.self) { segment($0) }
                }
                Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow {
                        segment(.all)
                        segment(.decide)
                    }
                    GridRow {
                        segment(.test)
                        segment(.do)
                    }
                }
            }
            .padding(N.labelGap)
            .background(RoundedRectangle(cornerRadius: M.cardRadius).fill(C.sunk))
            .padding(.horizontal, M.side)
            .padding(.vertical, N.bodyTop)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Kind of item")
        }
        .buttonStyle(PhonePlainStyle())
    }

    private func segment(_ kind: NeedsYouFilter.Kind) -> some View {
        let on = filter.kind == kind
        let count = matches.counts[kind, default: 0]
        return Button {
            filter.kind = kind
        } label: {
            HStack(spacing: N.labelGap) {
                Text(kind.rawValue).phoneFont(N.linkSize, .medium)
                Text("\(count)").phoneFont(N.metaSize).monospacedDigit()
            }
            .foregroundStyle(on ? C.text : C.soft)
            .padding(.horizontal, N.buttonSide)
            .frame(minWidth: M.tap, minHeight: M.tap)
            .fixedSize()
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: N.linkRadius).fill(on ? C.surface : .clear))
            .contentShape(Rectangle())
        }
        .accessibilityLabel(kind.rawValue)
        .accessibilityValue(count == 1 ? "1 item" : "\(count) items")
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("needsYou.filter.\(kind.rawValue.lowercased())")
    }

    private var machineMenu: some View {
        let selected = matches.machines.first { $0.id == filter.recordID }
        let label = filter.recordID == nil ? "All Macs" : selected?.label ?? "Selected Mac"
        return Menu {
            Picker("Machine", selection: Binding(get: { filter.recordID }, set: { filter.selectMachine($0) })) {
                Text("All Macs").tag(String?.none)
                if let id = filter.recordID, selected == nil {
                    Text("No items on this Mac").tag(Optional(id)).disabled(true)
                }
                ForEach(matches.machines) { machine in
                    Text(verbatim: machine.label).tag(Optional(machine.id))
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: N.laterGap) {
                Image(systemName: "desktopcomputer")
                Text(verbatim: label).lineLimit(1)
                Image(systemName: "chevron.down").phoneFont(N.laterIcon, .semibold)
            }
            .phoneFont(N.linkSize, .medium)
            .foregroundStyle(filter.recordID == nil ? C.soft : C.text)
            .frame(minHeight: M.tap)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .accessibilityLabel("Machine")
        .accessibilityValue(label)
        .accessibilityIdentifier("needsYou.filter.machine")
    }
}
