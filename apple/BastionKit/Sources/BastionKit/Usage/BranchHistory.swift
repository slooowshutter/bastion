import Foundation

/// A snapshot of local branch refs. A commit can predate the workspace that now holds it.
public struct BranchHistory: Equatable, Sendable {
    public struct Request: Equatable, Sendable {
        public let target: BNReadBranchCommits

        public init?(workspace: BNWorkspace, project: BNProject) {
            guard workspace.state == .ready, workspace.archivedMs == 0,
                  workspace.moveID.isEmpty, workspace.movedToHostID.isEmpty, workspace.movedMs == 0,
                  BastionID.isValid(workspace.workspaceID), BastionID.isValid(project.projectID),
                  workspace.projectID.utf8.elementsEqual(project.projectID.utf8),
                  BranchHistory.validTime(workspace.createdMs), project.kind == .git, !project.chief,
                  project.hasSettings, project.settingsError.isEmpty,
                  Self.validRef(workspace.branch), Self.validRef(project.settings.baseBranch) else { return nil }
            var value = BNReadBranchCommits()
            value.workspaceID = workspace.workspaceID
            value.projectID = project.projectID
            value.workspaceCreatedMs = workspace.createdMs
            value.branch = workspace.branch
            value.baseBranch = project.settings.baseBranch
            target = value
        }

        static func validRef(_ name: String) -> Bool {
            ChatToolAccess.validID(name) && !name.hasPrefix("-") && !name.hasSuffix(".")
                && !name.contains("..") && !name.contains("@{") && !name.contains(where: { "~^:?*[\\".contains($0) })
                && name.split(separator: "/", omittingEmptySubsequences: false).allSatisfy {
                    !$0.isEmpty && !$0.hasPrefix(".") && !$0.hasSuffix(".lock")
                }
        }

        func matches(_ value: BNReadBranchCommits) -> Bool {
            target == value && target.branch.utf8.elementsEqual(value.branch.utf8)
                && target.baseBranch.utf8.elementsEqual(value.baseBranch.utf8)
        }

        public static func == (lhs: Self, rhs: Self) -> Bool { lhs.matches(rhs.target) }
    }

    public let request: Request
    public let hostID: String
    public let head: String
    public let base: String
    public let remoteBase: Bool
    public let commits: [BNBranchCommit]
    public let cut: Bool

    // Identical snapshots can come from different connections. Only the
    // original connection may use one to authorize a Check.
    let checkSource: (connection: UUID, generation: Int)?

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.request == rhs.request && lhs.hostID == rhs.hostID && lhs.head == rhs.head && lhs.base == rhs.base
            && lhs.remoteBase == rhs.remoteBase && lhs.commits == rhs.commits && lhs.cut == rhs.cut
    }

    public enum LineTotals: Equatable, Sendable {
        case complete(added: UInt64, removed: UInt64)
        case incomplete
        case overflow
    }

    /// Counts committed text changes from the first millisecond up to, but excluding, the second.
    public func lineTotals(from: UInt64, before: UInt64) -> LineTotals {
        guard !cut, Self.validTime(from), Self.validTime(before), from < before else { return .incomplete }
        var added: UInt64 = 0, removed: UInt64 = 0
        // History follows ancestry, so a commit outside the window cannot end the search.
        for commit in commits where commit.committedMs >= from && commit.committedMs < before {
            let plus = added.addingReportingOverflow(commit.linesAdded)
            let minus = removed.addingReportingOverflow(commit.linesRemoved)
            guard !plus.overflow, !minus.overflow else { return .overflow }
            added = plus.partialValue
            removed = minus.partialValue
        }
        return .complete(added: added, removed: removed)
    }

    static func validTime(_ ms: UInt64) -> Bool {
        ms > 0 && ms <= UInt64(Date.distantFuture.timeIntervalSince1970 * 1_000)
    }

    static func objectID(_ value: String) -> Bool {
        let bytes = value.utf8
        // Git's full hexadecimal SHA-1 and SHA-256 object names.
        return (bytes.count == 40 || bytes.count == 64) && bytes.contains(where: { $0 != 48 })
            && bytes.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    init?(_ value: BNBranchCommits, request: Request, hostID: String,
          checkSource: (connection: UUID, generation: Int)? = nil) throws {
        guard ChatToolAccess.validID(hostID), value.hasTarget, request.matches(value.target),
              Self.objectID(value.head), Self.objectID(value.base), value.base.utf8.count == value.head.utf8.count,
              value.commits.count <= Limits.usageRowsMax,
              value.commits.first.map({ $0.sha == value.head }) ?? !value.cut,
              try value.serializedData().count <= Limits.usageReportBytes else { return nil }
        var seen = Set<String>()
        var verified: [BNBranchCommit] = []
        for var commit in value.commits {
            guard Self.objectID(commit.sha), commit.sha.utf8.count == value.head.utf8.count,
                  commit.sha != value.base, seen.insert(commit.sha).inserted, Self.validTime(commit.committedMs),
                  commit.committedMs.isMultiple(of: 1_000), commit.subject.utf8.count <= Limits.prTitleMax,
                  commit.files != 0 || (commit.linesAdded == 0 && commit.linesRemoved == 0) else { return nil }
            let subject = commit.subject
            if subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || subject.contains("://")
                || subject.unicodeScalars.contains(where: {
                    $0.properties.generalCategory == .control || $0.properties.isBidiControl
                        || $0.properties.generalCategory == .lineSeparator || $0.properties.generalCategory == .paragraphSeparator
                }) || ToolCallText.sensitive(subject) {
                commit.subject = "Commit subject unavailable"
                commit.subjectCut = true
            }
            verified.append(commit)
        }
        self.request = request
        self.hostID = hostID
        self.checkSource = checkSource
        head = value.head
        base = value.base
        remoteBase = value.remoteBase
        cut = value.cut
        commits = verified
    }
}
