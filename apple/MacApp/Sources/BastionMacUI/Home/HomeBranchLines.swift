import AppKit
import BastionKit
import SwiftUI

struct HomeBranchLines: View {
    @ObservedObject var controller: WorkController
    @ObservedObject var model: DashboardModel
    let item: HomeProjectSummary
    let selected: @MainActor () -> Bool
    @Environment(\.timeZone) private var timeZone

    struct Choice: Equatable, Identifiable {
        let request: BranchHistory.Request
        let label: String
        var id: String { request.target.workspaceID }
    }

    private struct Source: Equatable {
        let context: HomeProjectDay
        let choices: [Choice]
    }

    private struct ButtonTarget: Equatable {
        let id = UUID()
        let source: Source
        let generation: Int
    }

    private struct Reading {
        let choice: Choice
        let scope: String
        let result: String
    }

    @State private var ready: ButtonTarget?
    @State private var pending: Task<Void, Never>?
    @State private var reading: Reading?
    @State private var background = false

    static func choices(in work: WorkState, project: BNProject, review: ReviewController, hostID: String) -> [Choice] {
        guard ToolCallText.safe(project.settings.baseBranch) == project.settings.baseBranch else { return [] }
        let spaces = work.workspaces.filter { $0.projectID == project.projectID && $0.archivedMs == 0 }
        let ids = Dictionary(grouping: work.workspaces, by: \.workspaceID)
        let branches = Dictionary(grouping: spaces, by: \.branch)
        let choices = spaces.compactMap { space -> Choice? in
            guard ids[space.workspaceID]?.count == 1, branches[space.branch]?.count == 1,
                  work.chief.home?.workspaceID != space.workspaceID,
                  let request = BranchHistory.Request(workspace: space, project: project),
                  let name = OrganizationAccounts.display(space.name),
                  ToolCallText.safe(space.branch) == space.branch else { return nil }
            if review.key == ReviewController.Key(hostID: hostID, workspaceID: space.workspaceID),
               let git = review.git, !git.branch.utf8.elementsEqual(space.branch.utf8) { return nil }
            return Choice(request: request, label: "\(space.branch) · \(name)")
        }
        let labels = Dictionary(grouping: choices, by: { $0.label.lowercased() })
        return choices.filter { labels[$0.label.lowercased()]?.count == 1 }
    }

    private var source: Source? {
        guard !background, let context = HomeProjectDay(item, controller: controller, model: model,
                                                        timeZone: timeZone, selected: selected),
              let app = model.registeredApp(), let host = app.hosts[item.id.hostID] else { return nil }
        let options = Self.choices(in: host.work, project: context.choice.repository, review: app.review, hostID: item.id.hostID)
        return options.isEmpty ? nil : Source(context: context, choices: options)
    }

    var body: some View {
        let key = source
        VStack(alignment: .leading, spacing: HomeOverviewMetrics.lineGap) {
            if let key, let ready, ready.source == key {
                Text(verbatim: "Lines committed today · \(item.project.machine)")
                    .font(model.look.ui(HomeOverviewMetrics.nameFont, .medium))
                    .accessibilityIdentifier("home.project.lines.source")
                if let reading {
                    Text(verbatim: "\(reading.choice.label) · \(reading.scope)")
                        .foregroundStyle(model.look.soft)
                        .accessibilityIdentifier("home.project.lines.scope")
                    Text(verbatim: reading.result).accessibilityIdentifier("home.project.lines.result")
                }
                if pending != nil {
                    Text("Checking local commits…").accessibilityIdentifier("home.project.lines.pending")
                } else {
                    if let choice = reading?.choice ?? (key.choices.count == 1 ? key.choices.first : nil) {
                        let action = reading == nil ? "Check \(choice.label)" : "Recheck"
                        Button { check(choice, ready) } label: { Text(verbatim: action) }
                            .buttonStyle(.bordered)
                            .accessibilityLabel(Text(verbatim: "Check lines committed today for \(choice.label) on \(item.project.machine)"))
                            .accessibilityIdentifier("home.project.lines.check")
                    }
                    if key.choices.count > 1 {
                        Menu("Check branch") {
                            ForEach(key.choices) { choice in
                                Button { check(choice, ready) } label: { Text(verbatim: choice.label) }
                            }
                        }
                        .accessibilityLabel(Text(verbatim: "Check lines committed today on \(item.project.machine)"))
                        .accessibilityIdentifier("home.project.lines.menu")
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .help("Local commits outside the base. Binary changes are excluded. A line can count more than once.")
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
        reading = nil
    }

    private func clear() {
        clearReading()
        ready = nil
    }

    private func current(_ button: ButtonTarget) -> Bool {
        guard ready == button, source == button.source, let board = model.owner?.dashboard else { return false }
        return !PageCover.isCovered(board.view, in: board.view.visibleRect)
    }

    private func check(_ choice: Choice, _ button: ButtonTarget) {
        let context = button.source.context
        let tap = model.clock()
        guard pending == nil, current(button), button.source.choices.contains(choice),
              let bounds = context.bounds(at: tap) else { return }
        reading = nil
        pending = Task {
            defer { if !Task.isCancelled { pending = nil } }
            guard !Task.isCancelled, current(button) else { return }
            let machine = context.machine
            var base = "Base"
            let text: String
            do {
                let report = try await machine.connection.branchHistory(choice.request, generation: button.generation,
                                                                          expectedHostID: machine.welcome)
                base = report.remoteBase ? "Origin tracking base" : "Local base"
                switch report.lineTotals(from: bounds.start, before: bounds.end) {
                case .complete(let added, let removed): text = "\(added) added · \(removed) removed"
                case .incomplete: text = "Incomplete history. Line totals unavailable."
                case .overflow: text = "Line totals are too large to show."
                }
            } catch {
                text = (error as? CommandError)?.code == .invalidArgument
                    ? "This Mac does not support branch history."
                    : "Couldn’t verify the local branch history. Check the branch and try again."
            }
            let generation = await machine.connection.chatActionGeneration
            guard !Task.isCancelled, generation == button.generation, current(button) else { return }
            let style = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: context.zone)
            let scope = "\(base) \(choice.request.target.baseBranch) · through \(tap.formatted(style))"
            reading = Reading(choice: choice, scope: scope, result: text)
        }
    }
}
