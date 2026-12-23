import SwiftUI

/// The workspace owner supplies the same verified visit and report period as the individual turns.
public struct WorkspaceFamilyRead {
    let prepare: @MainActor (String) -> AgentBranchReport.Request?
    let read: @MainActor (AgentBranchReport.Request) async throws -> AgentBranchReport

    public init(
        prepare: @escaping @MainActor (_ rootID: String) -> AgentBranchReport.Request?,
        read: @escaping @MainActor (_ request: AgentBranchReport.Request) async throws -> AgentBranchReport
    ) {
        self.prepare = prepare
        self.read = read
    }
}

@MainActor
final class WorkspaceFamilyReader<Visit: Equatable>: ObservableObject {
    typealias Scope = WorkspaceUsageTurnsReader<Visit>.Scope

    enum Phase {
        case reading
        case unavailable
        case ready(AgentBranchReport)
    }

    struct Selection {
        let scope: Scope
        let root: String
        let request: AgentBranchReport.Request?
        var phase: Phase

        func summary(for member: WorkspaceUsageBranches.Member) -> String? {
            guard member.root == root, case .ready(let report) = phase else { return nil }
            return report.summary(for: member.id, includingChildren: false)
        }
    }

    @Published private(set) var selection: Selection?
    private(set) var revision = UUID()
    private(set) var task: Task<Void, Never>?

    func close() {
        task?.cancel()
        task = nil
        revision = UUID()
        selection = nil
    }

    func shown(in scope: Scope, branches: WorkspaceUsageBranches, folded: Set<String>,
               source: WorkspaceFamilyRead?) -> Selection? {
        guard let source, let selection, selection.scope == scope, !folded.contains(selection.root) else { return nil }
        if let request = selection.request {
            guard branches.matches(request), source.prepare(selection.root) == request else { return nil }
        }
        return selection
    }

    func open(_ root: String, in scope: Scope, branches: WorkspaceUsageBranches,
              source: WorkspaceFamilyRead, revision shown: UUID) {
        guard shown == revision else { return }
        if task != nil, selection?.scope == scope, selection?.root == root { return }
        close()
        guard let request = source.prepare(root), request.rootID == root,
              request.interval == scope.interval, branches.matches(request) else {
            selection = Selection(scope: scope, root: root, request: nil, phase: .unavailable)
            return
        }
        selection = Selection(scope: scope, root: root, request: request, phase: .reading)
        let visit = revision
        task = Task { [weak self] in
            guard !Task.isCancelled, self?.revision == visit else { return }
            guard source.prepare(root) == request else { self?.close(); return }
            let phase: Phase
            do {
                let report = try await source.read(request)
                phase = report.request == request && report.hostID.utf8.elementsEqual(scope.host)
                    ? .ready(report) : .unavailable
            } catch {
                // Provider errors may include private chat details.
                phase = .unavailable
            }
            guard !Task.isCancelled, let self, self.revision == visit else { return }
            guard source.prepare(root) == request else { self.close(); return }
            self.task = nil
            self.selection?.phase = phase
        }
    }
}
