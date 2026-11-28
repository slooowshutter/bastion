import Foundation
import Testing

@testable import BastionKit

// Extra tests of card A25a: the parts of the rows that the acceptance tests
// do not reach. The rules are in the doc comments of `Review/FileTree.swift`.

@Test func a25a_aFolderAndAFileOfTheSameNameAreTwoRows() {
    let items = [
        FileItem(path: "dir/x/y.txt"),
        FileItem(path: "dir/x", state: .modified),
    ]
    let rows = FileTree.rows(items, expanded: ["dir"])
    #expect(rows.map(\.name) == ["dir", "x", "x"])
    #expect(rows[1].kind == .folder && rows[1].id == "dir/x")
    #expect(rows[2].kind == .file && rows[2].name == "x" && rows[2].state == .modified)
}

@Test func a25a_theRankOfAQueryLongerThanThePath() {
    let path = "web/a.ts"
    // No rule holds: the query is not a piece of the path, and its
    // characters are not a subsequence of the path.
    #expect(FileTree.rank(query: "web/a.ts/extra", path: path) == nil)
    #expect(FileTree.rank(query: "weba.tsextra", path: path) == nil)
    // The name is a piece of the query, not the other way around.
    #expect(FileTree.rank(query: "a.tsx", path: path) == nil)
}
