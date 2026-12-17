import AppKit
import BastionKit
import SwiftUI

/// Both daily checks belong to one visible project, pairing and local calendar day.
struct HomeProjectDay: Equatable {
    let choice: HomeProjectChoice
    let machine: LiveMachineTarget
    let generation: Int
    let epoch: UInt32
    let visit: UUID
    let placement: UUID
    let registration: Int
    let day: Date
    let zone: TimeZone
    private let origin: Data

    @MainActor init?(_ item: HomeProjectSummary, controller: WorkController, model: DashboardModel,
                     timeZone: TimeZone, selected: @MainActor () -> Bool) {
        let id = item.id.hostID
        guard !model.isFixture, !model.needsYou.windowHidden, !model.needsYou.cover.covered,
              let board = model.owner?.dashboard, board.model === model, board.isInHome || board.isInFront,
              let app = model.registeredApp(), app.work === controller, app.appIsActive(), selected(),
              let choice = controller.homeProject(item.project, in: model),
              let machine = LiveMachineTarget.resolve(id, in: app), BastionID.isValid(machine.welcome),
              app.hosts.values.count(where: { $0.welcomeHostID == machine.welcome }) == 1,
              let host = app.hosts[id], let generation = app.dashboardGeneration(id), let epoch = host.state.epoch
        else { return nil }
        let project = choice.repository
        guard project.kind == .git, !project.chief, project.unknownFields.data.isEmpty,
              BastionID.isValid(project.projectID), project.createdMs > 0, project.createdMs == item.createdMs,
              project.organizationID == item.organizationID, project.originURL.utf8.elementsEqual(item.origin),
              host.work.projects.filter({ $0.projectID == project.projectID }) == [project] else { return nil }
        self.choice = choice
        self.machine = machine
        self.generation = generation
        self.epoch = epoch
        origin = item.origin
        visit = model.overviewVisit
        placement = board.placement
        registration = model.appGeneration
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: timeZone.identifier) ?? timeZone
        day = calendar.startOfDay(for: model.clock())
        zone = calendar.timeZone
    }

    func bounds(at tap: Date) -> (start: UInt64, end: UInt64)? {
        guard let start = UInt64(exactly: (day.timeIntervalSince1970 * 1000).rounded(.down)),
              let end = UInt64(exactly: (tap.timeIntervalSince1970 * 1000).rounded(.down)),
              start > 0, start < end else { return nil }
        return (start, end)
    }
}

struct HomeProjectMerges: View {
    @ObservedObject var controller: WorkController
    @ObservedObject var model: DashboardModel
    let item: HomeProjectSummary
    let selected: @MainActor () -> Bool
    @Environment(\.timeZone) private var timeZone

    private struct Source: Equatable {
        let context: HomeProjectDay
        let owner: BNOrganization
        let repo: String
    }

    // Dashboard and Connection count reconnects separately. A button binds both.
    private struct ButtonTarget: Equatable {
        let id = UUID()
        let source: Source
        let generation: Int
    }

    private struct Reading {
        let id = UUID()
        let detail: String
        let merges: [ProjectMergeReport.Merge]
    }

    @State private var ready: ButtonTarget?
    @State private var pending: Task<Void, Never>?
    @State private var result: Reading?
    @State private var expanded: UUID?
    @State private var background = false

    private var source: Source? {
        guard !background, let context = HomeProjectDay(item, controller: controller, model: model,
                                                        timeZone: timeZone, selected: selected),
              let target = context.choice.addition, target.machine == context.machine,
              let owner = target.organization, owner.unknownFields.data.isEmpty, owner.createdMs > 0,
              BastionID.isValid(owner.organizationID), BastionID.isValid(owner.gitLoginID),
              let login = target.login, login.unknownFields.data.isEmpty, login.state == .loggedIn,
              login.gitLoginID == owner.gitLoginID else { return nil }
        let project = context.choice.repository
        guard project.organizationID == owner.organizationID, let repo = ProjectMergeReport.repository(project.originURL),
              let projects = model.registeredApp()?.hosts[item.id.hostID]?.work.projects,
              projects.count(where: { ProjectMergeReport.repository($0.originURL)?.lowercased() == repo.lowercased() }) == 1
        else { return nil }
        return Source(context: context, owner: owner, repo: repo)
    }

    var body: some View {
        let key = source
        VStack(alignment: .leading, spacing: HomeOverviewMetrics.lineGap) {
            if let key, let ready, ready.source == key {
                let scope = "\(key.repo) on \(item.project.machine)"
                let action = result == nil ? "Check merged today" : "Recheck"
                Text(verbatim: "Merged today · \(scope)")
                    .font(model.look.ui(HomeOverviewMetrics.nameFont, .medium))
                    .accessibilityIdentifier("home.project.merges.source")
                if let result {
                    Text(verbatim: result.detail).foregroundStyle(model.look.soft)
                        .accessibilityIdentifier("home.project.merges.result")
                }
                if pending != nil {
                    Text("Checking GitHub…").accessibilityIdentifier("home.project.merges.pending")
                } else {
                    Button(action) { check(ready) }
                        .buttonStyle(.bordered)
                        .accessibilityLabel(Text(verbatim: "\(action) on GitHub for \(scope)"))
                        .accessibilityIdentifier("home.project.merges.check")
                }
                if let result, !result.merges.isEmpty {
                    let open = expanded == result.id
                    Button {
                        guard self.result?.id == result.id else { return }
                        expanded = open ? nil : result.id
                    } label: {
                        Label("Recent merges", systemImage: open ? "chevron.down" : "chevron.right")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: "Recent merges for \(scope)"))
                    .accessibilityValue(open ? "Expanded" : "Collapsed")
                    .accessibilityIdentifier("home.project.merges.recent")
                    if open {
                        ForEach(result.merges, id: \.number) { merge in
                            Text(verbatim: merge.detail(in: key.context.zone))
                                .accessibilityIdentifier("home.project.merges.row.\(merge.number)")
                        }
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .task(id: key) {
            guard !Task.isCancelled else { return }
            clear()
            guard let key, let generation = await key.context.machine.connection.chatActionGeneration,
                  !Task.isCancelled, source == key else { return }
            ready = ButtonTarget(source: key, generation: generation)
        }
        .onDisappear { clear() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            background = true
            clear()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in background = false }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in clearReading() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in clearReading() }
    }

    private func clearReading() {
        pending?.cancel()
        pending = nil
        result = nil
    }

    private func clear() {
        clearReading()
        ready = nil
    }

    private func current(_ button: ButtonTarget) -> Bool {
        guard ready == button, source == button.source, let board = model.owner?.dashboard else { return false }
        return !PageCover.isCovered(board.view, in: board.view.visibleRect)
    }

    private func check(_ button: ButtonTarget) {
        let key = button.source.context
        let tap = model.clock()
        guard pending == nil, current(button), let bounds = key.bounds(at: tap) else { return }
        result = nil
        pending = Task {
            defer { if !Task.isCancelled { pending = nil } }
            guard !Task.isCancelled, current(button) else { return }
            let text: String
            let merges: [ProjectMergeReport.Merge]
            do {
                let report = try await key.machine.connection.projectMergeReport(
                    project: key.choice.repository, organization: button.source.owner, fromMs: bounds.start, throughMs: bounds.end,
                    generation: button.generation, expectedHostID: key.machine.welcome)
                merges = report.merges
                let count = report.count
                if report.cut && count == 0 {
                    text = "Incomplete results"
                } else {
                    text = (report.cut ? "At least " : "") + "\(count) " + (count == 1 ? "pull request" : "pull requests")
                }
            } catch {
                text = "Count unavailable"
                merges = []
            }
            guard !Task.isCancelled, current(button) else { return }
            let style = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: key.zone)
            result = Reading(detail: "\(text) · GitHub through \(tap.formatted(style))", merges: merges)
        }
    }
}
