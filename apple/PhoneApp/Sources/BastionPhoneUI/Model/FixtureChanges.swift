import BastionKit

#if DEBUG || targetEnvironment(simulator)
/// The two sample series behind the Admin charts. Both replies and the watched
/// counts use the same rows as the existing PhoneSample workspace.
enum FixtureChanges {
    static let id = "ws-admin"
    private static let overview = "admin/charts/overview.csv"
    private static let traffic = "admin/charts/traffic.csv"
    private static let sample = PhoneSample.workspaces.first { $0.id == id }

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
