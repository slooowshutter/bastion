import BastionKit
import Combine
import Foundation

/// A snapshot of local refs. Switching Feed layouts keeps a completed snapshot
/// for the same source, but retires every old button and in-flight request.
@MainActor final class FeedCommits: ObservableObject {
    struct Target: Equatable {
        let view: ObjectIdentifier
        let machine: LiveMachineTarget
        let source: FeedReview.Source
        let reviewVisit: UUID
        let request: BranchHistory.Request
    }

    struct Display {
        var report: BranchHistory?
        var problem: String?
        var busy = false
        var check: (@MainActor () -> Void)?
        var changes: (@MainActor () -> Void)?
    }

    @Published private(set) var display: Display?
    private weak var panel: WorkspaceFeedPanel?
    private var target: Target?
    private var layout: WorkspaceFeed.Layout?
    private var visit = UUID()
    private var task: Task<Void, Never>?
    private var generation: Int?

    var current: Display? {
        guard let target, panel?.commitTarget() == target else { return nil }
        return display
    }

    func follow(_ panel: WorkspaceFeedPanel, target next: Target?) {
        guard target != next || layout != panel.layout else { return }
        let retained = target == next ? display?.report : nil
        self.panel = panel
        target = next
        layout = panel.layout
        task?.cancel()
        task = nil
        display = nil
        visit = UUID()
        let ticket = visit
        guard let next else { return }
        task = Task { [weak self, weak panel] in
            let connection = next.machine.connection
            let version = await connection.connectionVersion
            let active = await connection.chatActionGeneration
            guard let self, !Task.isCancelled, visit == ticket, panel?.commitTarget() == next else { return }
            task = nil
            guard let active else { return }
            guard version == Limits.protocolVersion else {
                display = Display(problem: "Update Bastion on this Mac to check commits.")
                return
            }
            present(active, report: active == generation ? retained : nil)
        }
    }

    private func present(_ generation: Int, report: BranchHistory? = nil, problem: String? = nil) {
        self.generation = generation
        visit = UUID()
        let ticket = visit
        display = Display(report: report, problem: problem, check: { [weak self] in
            self?.read(ticket, generation: generation)
        }, changes: { [weak self] in
            guard let self, visit == ticket, let target, display?.report != nil else { return }
            panel?.openCommitChanges(for: target)
        })
    }

    private func read(_ ticket: UUID, generation: Int) {
        guard ticket == visit, task == nil, let target, panel?.commitTarget() == target,
              panel?.canCheckCommits == true else { return }
        visit = UUID()
        let action = visit
        display = Display(busy: true)
        task = Task { [weak self] in
            guard let self, !Task.isCancelled, visit == action else { return }
            guard panel?.commitTarget() == target, panel?.canCheckCommits == true else {
                task = nil
                present(generation)
                panel?.follow()
                return
            }
            let connection = target.machine.connection
            let report: BranchHistory?
            let problem: String?
            do {
                report = try await connection.branchHistory(target.request, generation: generation, expectedHostID: target.machine.welcome)
                problem = nil
            } catch {
                report = nil
                problem = (error as? CommandError)?.code == .invalidArgument
                    ? "This Mac couldn’t provide branch history. Check for an update."
                    : "Couldn’t verify the local branch history. Check the branch and try again."
            }
            let active = await connection.chatActionGeneration
            guard !Task.isCancelled, visit == action else { return }
            task = nil
            guard let panel, active == generation, panel.commitTarget() == target, panel.canCheckCommits else {
                display = nil
                layout = nil
                self.panel?.follow()
                return
            }
            present(generation, report: report, problem: problem)
        }
    }
}
