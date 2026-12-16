import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home

@MainActor @Observable final class PhoneBranchLines {
    typealias Day = PhoneProjectMerges.Day

    struct Choice: Identifiable, Equatable {
        let id: PhoneGitKey
        let tools: PhoneProjectTools
        let machine: PhoneMachineLink.ID
        let request: BranchHistory.Request
        let origin: [UInt8]
        let label: String
    }

    enum Status: Equatable {
        case checking, incomplete, overflow
        case unavailable(String)
        case checked(added: UInt64, removed: UInt64)

        init(_ report: BranchHistory, bounds: (from: UInt64, through: UInt64)) {
            // History is ordered by ancestry. Even an old commit can precede one from today.
            guard !report.cut else { self = .incomplete; return }
            var added: UInt64 = 0, removed: UInt64 = 0
            for commit in report.commits where commit.committedMs >= bounds.from && commit.committedMs < bounds.through {
                let plus = added.addingReportingOverflow(commit.linesAdded)
                let minus = removed.addingReportingOverflow(commit.linesRemoved)
                guard !plus.overflow, !minus.overflow else { self = .overflow; return }
                added = plus.partialValue
                removed = minus.partialValue
            }
            self = .checked(added: added, removed: removed)
        }

        var text: String {
            switch self {
            case .checking: "Checking local commits…"
            case .incomplete: "Incomplete history. Line totals unavailable."
            case .overflow: "Line totals are too large to show."
            case .unavailable(let reason): "History unavailable. " + reason
            case .checked(let added, let removed): "\(added) added · \(removed) removed"
            }
        }
    }

    struct Reading {
        let choice: Choice
        let day: Day
        let tap: Date
        var status: Status = .checking
        var remoteBase: Bool?

        var scope: String {
            let base = choice.request.target.baseBranch
            var style = Date.FormatStyle(date: .omitted, time: .shortened)
            style.timeZone = day.zone
            let source = remoteBase.map { $0 ? "Origin tracking base" : "Local base" } ?? "Base"
            return "\(source) \(base) · through \(tap.formatted(style))"
        }
    }

    private(set) var visit = UUID()
    private(set) var reading: Reading?
    private var task: Task<Void, Never>?

    func choices(_ home: PhoneHomeValues, model: PhoneModel) -> [Choice] {
        guard model.presence.active else { return [] }
        var options: [Choice] = []
        let projects = Dictionary(grouping: home.projects, by: \.recordID)
        let machines = Dictionary(grouping: home.machines, by: { $0.machine.name.lowercased() })
        for row in home.machines {
            let record = row.recordID
            guard machines[row.machine.name.lowercased()]?.count == 1, let known = projects[record],
                  let connection = model.connection(ofRecord: record),
                  let mac = PhoneMachineLink(record, hosts: model.hosts, connection: connection,
                                             generation: model.modelListsConnection[record, default: 0]),
                  mac.matches(row), mac.id.commandGeneration > 0, BastionID.isValid(mac.id.source.hostID) else { continue }
            let work = mac.host.work
            let byProject = Dictionary(grouping: work.workspaces, by: \.projectID)
            let byID = Dictionary(grouping: work.workspaces, by: \.workspaceID)
            for project in known {
                guard let spaces = byProject[project.projectID],
                      let live = work.projects.first(where: { $0.projectID == project.projectID }), live.kind == .git,
                      ToolCallText.safe(live.settings.baseBranch) == live.settings.baseBranch,
                      let tools = PhoneProjectTools(project, in: home, model: model, visit: visit) else { continue }
                let byBranch = Dictionary(grouping: spaces.filter { $0.archivedMs == 0 }, by: \.branch)
                for space in spaces {
                    let key = PhoneGitKey(recordID: record, workspaceID: space.workspaceID)
                    let git = model.gitWatchers[key] == nil ? nil : model.gits[key]
                    guard byID[space.workspaceID]?.count == 1, byBranch[space.branch]?.count == 1,
                          work.chief.home?.workspaceID != space.workspaceID, git?.ended == nil,
                          git?.state.map({ $0.branch.utf8.elementsEqual(space.branch.utf8) }) != false,
                          let request = BranchHistory.Request(workspace: space, project: live),
                          let name = OrganizationAccounts.display(space.name),
                          ToolCallText.safe(space.branch) == space.branch else { continue }
                    let label = "\(space.branch) · \(name) · \(project.name) on \(row.machine.name)"
                    options.append(Choice(id: key, tools: tools, machine: mac.id, request: request,
                                          origin: Array(live.originURL.utf8), label: label))
                }
            }
        }
        let labels = Dictionary(grouping: options, by: { $0.label.lowercased() })
        return options.filter { labels[$0.label.lowercased()]?.count == 1 }
    }

    func current(in choices: [Choice], day: Day) -> Reading? {
        guard let reading, reading.day == day, choices.contains(reading.choice) else { return nil }
        return reading
    }

    func leave() {
        task?.cancel()
        task = nil
        reading = nil
        visit = UUID()
    }

    func check(_ choice: Choice, day: Day, home: PhoneHomeValues, model: PhoneModel) {
        let tap = Date()
        guard choice.tools.visit == visit, reading?.status != .checking || reading?.choice != choice,
              let bounds = day.bounds(at: tap) else { return }
        task?.cancel()
        reading = Reading(choice: choice, day: day, tap: tap)
        task = Task {
            @MainActor func current() -> Bool {
                day == Day(Date(), zone: day.zone) && choices(home, model: model).contains(choice)
            }
            guard !Task.isCancelled else { return }
            guard current(), let connection = model.connection(ofRecord: choice.id.recordID) else { leave(); return }
            let status: Status
            var remote: Bool?
            do {
                let report = try await connection.branchHistory(choice.request, generation: choice.machine.commandGeneration,
                                                                expectedHostID: choice.machine.source.hostID)
                remote = report.remoteBase
                status = Status(report, bounds: bounds)
            } catch {
                status = .unavailable(PhoneCreateError.of(error).message)
            }
            guard !Task.isCancelled else { return }
            guard current() else { leave(); return }
            reading?.remoteBase = remote
            reading?.status = status
            task = nil
        }
    }
}

struct PhoneBranchLinesMenu: View {
    let home: PhoneHomeValues
    let model: PhoneModel
    let now: Date
    @Environment(\.timeZone) private var zone
    @State private var checks = PhoneBranchLines()

    var body: some View {
        let choices = checks.choices(home, model: model)
        let day = PhoneBranchLines.Day(now, zone: zone)
        VStack(alignment: .leading, spacing: 0) {
            if !choices.isEmpty {
                Menu {
                    ForEach(choices) { choice in
                        Button { checks.check(choice, day: day, home: home, model: model) } label: {
                            Text(verbatim: choice.label)
                        }
                    }
                } label: {
                    HStack(spacing: H.gap) {
                        Text("Lines committed today").phoneFont(H.rowSize, .medium).foregroundStyle(C.text)
                        Spacer(minLength: 0)
                        Text("Check branch").phoneFont(H.detailSize, .medium)
                        Image(systemName: "chevron.down")
                    }
                    .foregroundStyle(C.accent)
                    .frame(minHeight: PhoneTheme.Metric.tap)
                }
                .accessibilityIdentifier("home.lines.menu")
                if let reading = checks.current(in: choices, day: day) {
                    HStack(spacing: H.gap) {
                        VStack(alignment: .leading) {
                            Text(verbatim: reading.choice.label).accessibilityIdentifier("home.lines.source")
                            Text(verbatim: reading.scope).foregroundStyle(C.soft).accessibilityIdentifier("home.lines.scope")
                            Text(verbatim: reading.status.text).fontWeight(.medium).accessibilityIdentifier("home.lines.result")
                        }
                        .foregroundStyle(C.text)
                        Spacer(minLength: 0)
                        if reading.status == .checking {
                            ProgressView().controlSize(.small)
                        } else {
                            Button {
                                checks.check(reading.choice, day: day, home: home, model: model)
                            } label: {
                                Text("Recheck").frame(minHeight: PhoneTheme.Metric.tap)
                            }
                            .foregroundStyle(C.accent)
                            .accessibilityIdentifier("home.lines.recheck")
                        }
                    }
                    .phoneFont(H.detailSize)
                    .fixedSize(horizontal: false, vertical: true)
                    Text("Local commits outside the base. Binary changes are excluded. A line can count more than once.")
                        .phoneFont(H.detailSize).foregroundStyle(C.soft)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .onChange(of: choices) { old, _ in
            if old.first?.tools.visit == checks.visit { checks.leave() }
        }
        .onChange(of: day) { checks.leave() }
        .onDisappear { checks.leave() }
    }
}
