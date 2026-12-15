import BastionKit
import Foundation

#if DEBUG || targetEnvironment(simulator)
/// The two sample series behind the Admin charts. Both replies and the watched
/// counts use the same rows as the existing PhoneSample workspace.
enum FixtureChanges {
    static let sampleID = "ws-admin"
    static let historyEnabled = ProcessInfo.processInfo.arguments.contains("--fixture-branch-history")
    static let id = historyEnabled ? "acc448d2-8d37-45ee-a147-a9b4e6493826" : sampleID
    private static let overview = "admin/charts/overview.csv"
    private static let traffic = "admin/charts/traffic.csv"
    private static let sample = PhoneSample.workspaces.first { $0.id == sampleID }

    static func history(_ request: BNReadBranchCommits, in snapshot: BNHostSnapshot) -> BNBranchCommits? {
        guard let space = snapshot.workspaces.first(where: { $0.workspaceID == request.workspaceID }),
              let project = snapshot.projects.first(where: { $0.projectID == space.projectID }),
              let expected = BranchHistory.Request(workspace: space, project: project),
              expected.target == request else { return nil }
        var result = BNBranchCommits()
        result.target = request
        result.base = summary.mergeBase
        result.remoteBase = true
        var traffic = BNBranchCommit()
        traffic.sha = String(repeating: "b", count: 40)
        traffic.subject = "Add daily traffic totals"
        traffic.committedMs = FixtureContent.secondTurnMs
        traffic.files = 1
        traffic.linesAdded = summary.added - summary.removed
        var overview = BNBranchCommit()
        overview.sha = String(repeating: "c", count: 40)
        overview.subject = "Correct the overview series"
        overview.committedMs = FixtureContent.firstTurnMs
        overview.files = 1
        overview.linesAdded = summary.removed
        overview.linesRemoved = summary.removed
        result.head = traffic.sha
        result.commits = [traffic, overview]
        return result
    }

    static let summary: BNWorkspaceDiff = {
        var diff = BNWorkspaceDiff()
        guard let sample, sample.added > sample.removed, sample.removed > 0 else { return diff }
        diff.base = "origin/main"
        diff.mergeBase = String(repeating: "a", count: 40)
        var edited = BNDiffEntry()
        edited.path = overview
        edited.status = .modified
        edited.removed = UInt32(sample.removed)
        edited.added = edited.removed
        var new = BNDiffEntry()
        new.path = traffic
        new.status = .added
        new.added = UInt32(sample.added - sample.removed)
        new.removed = 0
        diff.files = [edited, new]
        diff.added = UInt64(sample.added)
        diff.removed = UInt64(sample.removed)
        return diff
    }()

    static func file(_ request: BNDiffFile) throws(FixtureRefusal) -> BNFileDiff {
        guard PhoneChangesSource.valid(request.path), request.oldPath.isEmpty else {
            throw FixtureRefusal(code: .invalidArgument, message: "Invalid chart path or rename.")
        }
        var result = BNFileDiff()
        result.path = request.path
        guard let entry = summary.files.first(where: { $0.path == request.path }) else { return result }
        let path = entry.path
        let start = entry.status == .added ? "0" : "1"
        let old = entry.status == .added ? "/dev/null" : "a/" + path
        var rows = [
            "diff --git a/\(path) b/\(path)", "--- \(old)", "+++ b/\(path)",
            "@@ -\(start),\(entry.removed) +1,\(entry.added) @@",
        ]
        for day in 0..<entry.removed { rows.append("-\(day),\(day + 1)") }
        for day in 0..<entry.added { rows.append("+\(day),\(day + 2)") }
        result.text = rows.joined(separator: "\n") + "\n"
        return result
    }
}
#endif
