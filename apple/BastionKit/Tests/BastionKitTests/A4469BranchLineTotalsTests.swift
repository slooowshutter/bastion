import Testing
@testable import BastionKit

private func a4469History(_ edit: (inout BNBranchCommits) -> Void = { _ in }) throws -> BranchHistory? {
    let project = BNProject.with {
        $0.projectID = BastionID.make()
        $0.kind = .git
        $0.settings.baseBranch = "main"
    }
    let space = BNWorkspace.with {
        $0.workspaceID = BastionID.make()
        $0.projectID = project.projectID
        $0.state = .ready
        $0.branch = "work/café"
        $0.createdMs = 8_000
    }
    let request = try #require(BranchHistory.Request(workspace: space, project: project))
    func commit(_ digit: String, _ time: UInt64, _ added: UInt64, _ removed: UInt64) -> BNBranchCommit {
        .with {
            $0.sha = String(repeating: digit, count: 40)
            $0.committedMs = time
            $0.files = 1
            $0.linesAdded = added
            $0.linesRemoved = removed
        }
    }
    var reply = BNBranchCommits()
    reply.target = request.target
    reply.head = String(repeating: "a", count: 40)
    reply.base = String(repeating: "f", count: 40)
    reply.commits = [
        commit("a", 1_000, .max, .max), commit("b", 3_000, 2, 1),
        commit("c", 4_000, .max, .max), commit("d", 2_000, 7, 3)
    ]
    edit(&reply)
    return try BranchHistory(reply, request: request, hostID: BastionID.make())
}

@Test func a4469_countsTheEntireVerifiedHalfOpenWindowInAncestryOrder() throws {
    let history = try #require(try a4469History())
    #expect(history.lineTotals(from: 2_000, before: 4_000) == .complete(added: 9, removed: 4))
    #expect(history.lineTotals(from: 2_001, before: 3_001) == .complete(added: 2, removed: 1))
    #expect(history.lineTotals(from: 4_000, before: 5_000) == .complete(added: .max, removed: .max))
    #expect(history.lineTotals(from: 5_000, before: 6_000) == .complete(added: 0, removed: 0))
    let empty = try #require(try a4469History { $0.commits = []; $0.head = $0.base })
    #expect(empty.lineTotals(from: 2_000, before: 4_000) == .complete(added: 0, removed: 0))
    #expect(try a4469History { $0.target.branch = "work/cafe\u{301}" } == nil)
    #expect(try a4469History { $0.target.baseBranch = "develop" } == nil)
}

@Test func a4469_unprovenTotalsAreNeverReportedAsZeroOrPartialSums() throws {
    let history = try #require(try a4469History())
    #expect(history.lineTotals(from: 0, before: 4_000) == .incomplete)
    #expect(history.lineTotals(from: 2_000, before: .max) == .incomplete)
    #expect(history.lineTotals(from: 3_000, before: 3_000) == .incomplete)
    #expect(history.lineTotals(from: 4_000, before: 3_000) == .incomplete)
    let cut = try #require(try a4469History { $0.cut = true })
    #expect(cut.lineTotals(from: 2_000, before: 4_000) == .incomplete)
    #expect(cut.lineTotals(from: 5_000, before: 6_000) == .incomplete)
    let added = try #require(try a4469History { $0.commits[1].linesAdded = .max })
    let removed = try #require(try a4469History { $0.commits[1].linesRemoved = .max })
    #expect(added.lineTotals(from: 2_000, before: 4_000) == .overflow)
    #expect(removed.lineTotals(from: 2_000, before: 4_000) == .overflow)
}
