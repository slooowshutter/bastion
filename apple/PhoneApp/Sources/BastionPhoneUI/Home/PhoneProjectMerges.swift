import BastionKit
import SwiftUI

private typealias C = PhoneTheme.Color
private typealias H = PhoneTheme.Home

@MainActor @Observable final class PhoneProjectMerges {
    struct Choice: Identifiable, Equatable {
        let tools: PhoneProjectTools
        let repo: String
        let origin: String
        let login: BNGitLogin
        var id: String { tools.id }
        var label: String { repo + " on " + tools.project.machine.name }
    }

    struct Day: Equatable {
        let zone: TimeZone
        let start: Date

        init(_ now: Date, zone: TimeZone) {
            var calendar = Calendar(identifier: .iso8601)
            self.zone = TimeZone(identifier: zone.identifier) ?? zone
            calendar.timeZone = self.zone
            start = calendar.startOfDay(for: now)
        }

        func bounds(at tap: Date) -> (from: UInt64, through: UInt64)? {
            // Usage includes yesterday for comparison. Merges start at today's actual midnight.
            guard let window = PhoneToday.Window(now: tap, zone: zone), window.start == start,
                  let from = UInt64(exactly: (window.start.timeIntervalSince1970 * 1000).rounded(.down)),
                  from > 0, from < window.toMs else { return nil }
            return (from, window.toMs)
        }
    }

    enum Status: Equatable {
        case checking, unavailable
        case checked(count: Int, cut: Bool)

        var text: String {
            switch self {
            case .checking: "Checking GitHub…"
            case .unavailable: "GitHub count unavailable"
            case .checked(0, true): "Incomplete results"
            case .checked(let count, let cut):
                (cut ? "At least " : "") + "\(count) " + (count == 1 ? "pull request" : "pull requests")
            }
        }
    }

    struct Reading {
        let id = UUID()
        let choice: Choice
        let day: Day
        let through: Date
        var status: Status
        var merges: [ProjectMergeReport.Merge] = []

        var detail: String {
            guard case .checked = status else { return status.text }
            var style = Date.FormatStyle(date: .omitted, time: .shortened)
            style.timeZone = day.zone
            return status.text + " · GitHub through " + through.formatted(style)
        }
    }

    private(set) var visit = UUID()
    private(set) var reading: Reading?
    private var task: Task<Void, Never>?

    private func source(_ project: PhoneProject, home: PhoneHomeValues, model: PhoneModel, rail: PhoneRailHome.MergeCheck?)
        -> (choice: Choice, mac: PhoneMachineLink, project: BNProject, owner: BNOrganization)? {
        if let rail, !rail.allows(project, in: model) { return nil }
        let record = project.recordID
        guard model.presence.active, let tools = PhoneProjectTools(project, in: home, model: model, visit: visit),
              let machine = OrganizationAccounts.display(project.machine.name)?.lowercased(),
              home.machines.count(where: { OrganizationAccounts.display($0.machine.name)?.lowercased() == machine }) == 1,
              model.hosts.count(where: { OrganizationAccounts.display($0.record.name)?.lowercased() == machine }) == 1,
              let connection = model.connection(ofRecord: record),
              let mac = PhoneMachineLink(record, hosts: model.hosts, connection: connection,
                                         generation: model.modelListsConnection[record, default: 0]),
              mac.id.commandGeneration > 0, BastionID.isValid(mac.id.source.hostID) else { return nil }
        let work = mac.host.work
        guard let live = work.projects.first(where: { $0.projectID == project.projectID }), live.kind == .git,
              live.unknownFields.data.isEmpty,
              let repo = ProjectMergeReport.repository(live.originURL),
              work.projects.count(where: { ProjectMergeReport.repository($0.originURL)?.lowercased() == repo.lowercased() }) == 1,
              let owner = work.organizations.first(where: { $0.organizationID == live.organizationID }),
              owner.unknownFields.data.isEmpty,
              BastionID.isValid(owner.gitLoginID), work.gitLogins.count(where: { $0.gitLoginID == owner.gitLoginID }) == 1,
              let login = work.gitLogins.first(where: { $0.gitLoginID == owner.gitLoginID }),
              login.unknownFields.data.isEmpty, login.state == .loggedIn
        else { return nil }
        return (Choice(tools: tools, repo: repo, origin: live.originURL, login: login), mac, live, owner)
    }

    func choices(_ home: PhoneHomeValues, model: PhoneModel, rail: PhoneRailHome.MergeCheck? = nil) -> [Choice] {
        home.projects.compactMap { source($0, home: home, model: model, rail: rail)?.choice }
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

    func check(_ choice: Choice, day: Day, home: PhoneHomeValues, model: PhoneModel, rail: PhoneRailHome.MergeCheck? = nil) {
        let tap = Date()
        guard visit == choice.tools.visit, reading?.status != .checking || reading?.choice != choice,
              let bounds = day.bounds(at: tap),
              source(choice.tools.project, home: home, model: model, rail: rail)?.choice == choice else { return }
        task?.cancel()
        reading = Reading(choice: choice, day: day, through: tap, status: .checking)
        task = Task {
            guard !Task.isCancelled else { return }
            guard let live = source(choice.tools.project, home: home, model: model, rail: rail), live.choice == choice,
                  day.start == Day(Date(), zone: day.zone).start else { leave(); return }
            let result: Reading
            do {
                let report = try await live.mac.connection.projectMergeReport(
                    project: live.project, organization: live.owner, fromMs: bounds.from, throughMs: bounds.through,
                    generation: live.mac.id.commandGeneration, expectedHostID: live.mac.id.source.hostID)
                result = Reading(choice: choice, day: day, through: tap, status: .checked(count: report.count, cut: report.cut),
                                 merges: rail == nil ? report.merges : [])
            } catch {
                result = Reading(choice: choice, day: day, through: tap, status: .unavailable)
            }
            guard !Task.isCancelled else { return }
            guard source(choice.tools.project, home: home, model: model, rail: rail)?.choice == choice,
                  day.start == Day(Date(), zone: day.zone).start else { leave(); return }
            reading = result
            task = nil
        }
    }
}

struct PhoneProjectMergesMenu: View {
    let home: PhoneHomeValues
    let model: PhoneModel
    let now: Date
    var rail: PhoneRailHome.MergeCheck?
    @Environment(\.timeZone) private var zone
    @State private var checks = PhoneProjectMerges()
    @State private var expanded: UUID?

    var body: some View {
        let choices = checks.choices(home, model: model, rail: rail)
        let prefix = rail == nil ? "home.merges" : "rail.home.merges"
        let day = PhoneProjectMerges.Day(now, zone: zone)
        VStack(alignment: .leading, spacing: 0) {
            if !choices.isEmpty {
                Menu {
                    ForEach(choices) { choice in
                        Button { checks.check(choice, day: day, home: home, model: model, rail: rail) } label: {
                            Text(verbatim: choice.label)
                        }
                    }
                } label: {
                    HStack(spacing: H.gap) {
                        Text("Merged today").phoneFont(H.rowSize, .medium).foregroundStyle(C.text)
                        Spacer(minLength: 0)
                        Text(rail == nil ? "Check repository" : "Check").phoneFont(H.detailSize, .medium)
                        Image(systemName: "chevron.down")
                    }
                    .foregroundStyle(C.accent)
                    .frame(minHeight: PhoneTheme.Metric.tap)
                }
                .accessibilityIdentifier(prefix + ".menu")
                if let reading = checks.current(in: choices, day: day) {
                    let layout = rail == nil ? AnyLayout(HStackLayout(spacing: H.gap))
                        : AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                    layout {
                        VStack(alignment: .leading) {
                            Text(verbatim: reading.choice.label).foregroundStyle(C.text)
                                .accessibilityIdentifier(prefix + ".source")
                            Text(verbatim: reading.detail).foregroundStyle(C.soft)
                                .accessibilityIdentifier(prefix + ".result")
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        if rail == nil { Spacer(minLength: 0) }
                        if reading.status == .checking {
                            ProgressView().controlSize(.small)
                        } else {
                            Button {
                                checks.check(reading.choice, day: day, home: home, model: model, rail: rail)
                            } label: {
                                Text("Recheck").frame(minHeight: PhoneTheme.Metric.tap)
                            }
                            .foregroundStyle(C.accent)
                            .accessibilityIdentifier(prefix + ".recheck")
                        }
                    }
                    .phoneFont(H.detailSize)
                    if rail == nil, !reading.merges.isEmpty { recent(reading) }
                }
            }
        }
        .onChange(of: choices) { old, _ in
            // A menu captured before a disconnect stays invalid even if its rows come back.
            if old.first?.tools.visit == checks.visit { checks.leave() }
        }
        .onChange(of: day) { checks.leave() }
        .onDisappear { checks.leave() }
    }

    @ViewBuilder private func recent(_ reading: PhoneProjectMerges.Reading) -> some View {
        let open = expanded == reading.id
        Button {
            guard checks.reading?.id == reading.id else { return }
            expanded = open ? nil : reading.id
        } label: {
            HStack(spacing: H.gap) {
                Text("Recent merges")
                Spacer(minLength: 0)
                Image(systemName: open ? "chevron.up" : "chevron.down")
            }
            .frame(minHeight: PhoneTheme.Metric.tap)
            .contentShape(Rectangle())
        }
        .phoneFont(H.detailSize, .medium).foregroundStyle(C.accent)
        .accessibilityLabel(Text(verbatim: "Recent merges for \(reading.choice.label)"))
        .accessibilityValue(open ? "Expanded" : "Collapsed")
        .accessibilityIdentifier("home.merges.recent")
        if open {
            VStack(alignment: .leading, spacing: H.gap) {
                ForEach(reading.merges, id: \.number) { merge in
                    Text(verbatim: merge.detail(in: reading.day.zone))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("home.merges.row.\(merge.number)")
                }
            }
            .phoneFont(H.detailSize).foregroundStyle(C.text)
        }
    }
}
