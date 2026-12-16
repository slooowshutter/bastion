import BastionKit
import Combine
import Foundation

/// A layout change can keep the checked rows, but never a button or an unfinished read.
@MainActor
final class FeedRecentActivity: ObservableObject {
    struct Target: Equatable {
        let branch: FeedCommits.Target
        let request: RecentWorkspaceActivity.Request
        let organizationCreated: UInt64
    }

    struct Display {
        var report: RecentWorkspaceActivity?
        var problem: String?
        var busy = false
        var check: (@MainActor () -> Void)?
    }

    @Published private var display: Display?
    private weak var panel: WorkspaceFeedPanel?
    private var target: Target?
    private var layout: WorkspaceFeed.Layout?
    private var generation: Int?
    private var visit = UUID()
    private var task: Task<Void, Never>?

    var current: Display? {
        guard let target, panel?.recentTarget() == target else { return nil }
        return display
    }

    func follow(_ panel: WorkspaceFeedPanel, target next: Target?) {
        guard next != target || panel.layout != layout else { return }
        let retained = next == target ? display?.report : nil
        self.panel = panel
        target = next
        layout = panel.layout
        task?.cancel()
        task = nil
        display = nil
        visit = UUID()
        guard let next else { return }
        task = Task { [weak self, visit] in
            let connection = next.branch.machine.connection
            let version = await connection.connectionVersion
            let active = await connection.chatActionGeneration
            guard let self, !Task.isCancelled, self.visit == visit else { return }
            task = nil
            guard self.panel?.recentTarget() == next, let active else {
                target = nil
                return
            }
            guard version == Limits.protocolVersion else {
                display = Display(problem: "Update Bastion on this Mac to check recent activity.")
                return
            }
            let report = active == generation ? retained : nil
            generation = active
            present(report: report)
        }
    }

    private func present(report: RecentWorkspaceActivity? = nil, problem: String? = nil) {
        visit = UUID()
        display = Display(report: report, problem: problem, check: { [weak self, visit] in
            self?.read(visit)
        })
    }

    private func read(_ ticket: UUID) {
        guard ticket == visit, task == nil, let target, let generation, panel?.recentTarget() == target else { return }
        visit = UUID()
        display = Display(busy: true)
        task = Task { [weak self, visit] in
            guard let self, !Task.isCancelled, self.visit == visit else { return }
            guard panel?.recentTarget() == target else { retire(); return }
            let machine = target.branch.machine
            let result: RecentWorkspaceActivity?
            let message: String?
            do {
                result = try await machine.connection.readWorkspaceActivity(
                    target.request, generation: generation, expectedHostID: machine.welcome)
                message = nil
            } catch {
                result = nil
                message = (error as? CommandError)?.code == .invalidArgument
                    ? "Recent activity is unavailable. Check for an update on this Mac."
                    : "Couldn’t verify recent activity. Check the workspace and try again."
            }
            let current = await machine.connection.chatActionGeneration
            guard !Task.isCancelled, self.visit == visit else { return }
            task = nil
            guard current == generation, panel?.recentTarget() == target else { retire(); return }
            present(report: result, problem: message)
        }
    }

    private func retire() {
        task = nil
        display = nil
        target = nil
        panel?.follow()
    }
}
