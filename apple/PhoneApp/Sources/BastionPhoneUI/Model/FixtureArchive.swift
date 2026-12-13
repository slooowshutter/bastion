import BastionKit

#if DEBUG || targetEnvironment(simulator)
/// The review stays with the connection that requested it. Rechecking just the
/// wire preview would miss a different branch or a new chat that's still idle.
struct FixtureArchive: Equatable, Sendable {
    var workspace: BNWorkspace
    var generation: UInt64
    private let project: BNProject
    private let git: BNGitState
    private let chats: [BNChat]
    private let terminals: [BNTerminalInfo]

    init(
        _ id: String, snapshot: BNHostSnapshot, git: BNGitState?, generation: UInt64, restoring: Bool = false
    ) throws(FixtureRefusal) {
        let spaces = snapshot.workspaces.filter { $0.workspaceID == id }
        guard !id.isEmpty, spaces.count == 1, let space = spaces.first else {
            throw FixtureRefusal(code: .notFound, message: "The fixture host holds no such workspace.")
        }
        let projects = snapshot.projects.filter { $0.projectID == space.projectID }
        guard projects.count == 1, let project = projects.first, project.kind == .git, !project.chief,
            !space.projectID.isEmpty, snapshot.chief.workspaceID != id, space.chiefThreadID.isEmpty
        else {
            throw FixtureRefusal(code: .failedPrecondition, message: "Only ordinary Git workspaces can be archived or restored.")
        }
        guard space.state == (restoring ? .archived : .ready), space.step == .unspecified,
            space.movedToHostID.isEmpty, space.movedMs == 0, space.moveID.isEmpty,
            restoring ? space.archivedMs > 0 : space.archivedMs == 0
        else {
            throw FixtureRefusal(code: .failedPrecondition, message: "The workspace moved, is busy or is in the wrong state.")
        }
        guard let git, !space.branch.isEmpty, git.branch == space.branch else {
            throw FixtureRefusal(code: .failedPrecondition, message: "The fixture cannot confirm the workspace branch.")
        }
        self.workspace = space
        self.generation = generation
        self.project = project
        self.git = git
        self.chats = snapshot.chats.filter { $0.workspaceID == id }
        self.terminals = snapshot.terminals.filter { $0.workspaceID == id }
    }

    var preview: BNArchivePreview {
        var result = BNArchivePreview()
        result.runningChats = chats.filter { [.starting, .running, .requiresAction, .compacting].contains($0.state) }
            .map(\.chatID).sorted()
        result.liveTerminals = terminals.filter { $0.state != .exited }.map(\.terminalID).sorted()
        // The sample has checkpointed changes, but no paths outside the checkpoint.
        return result
    }

    func validate(_ choices: [BNArchiveChoice], reviewed: Self?) throws(FixtureRefusal) {
        guard choices.isEmpty else {
            throw FixtureRefusal(code: .invalidArgument, message: "The preview lists no files to move, delete or keep separately.")
        }
        guard reviewed == self else {
            throw FixtureRefusal(code: .failedPrecondition, message: "The workspace changed. Review it again before archiving.")
        }
        guard chats.allSatisfy({ ($0.state == .idle || $0.state == .exited) && $0.pendingApprovals == 0 && $0.queued == 0 }),
            preview.liveTerminals.isEmpty
        else {
            throw FixtureRefusal(code: .failedPrecondition, message: "Choose an idle fixture workspace with no waiting approvals or live terminals.")
        }
    }
}
#endif
