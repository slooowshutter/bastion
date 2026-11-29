import Foundation
import Testing

@testable import BastionKit

// Extra tests of card A27 for `UnifiedDiff.parse`, beyond the acceptance
// tests in `A27UnifiedDiffTests.swift`.

/// The lines of a hunk as "<old>|<new>|<sign><text>".
private func a27Shape(_ hunk: DiffHunk) -> [String] {
    hunk.lines.map { line in
        let sign = switch line.kind {
        case .context: " "
        case .added: "+"
        case .removed: "-"
        case .note: "\\"
        }
        return "\(line.oldLine.map(String.init) ?? "")|\(line.newLine.map(String.init) ?? "")|\(sign)\(line.text)"
    }
}

private func a27Numbers(_ hunk: DiffHunk) -> [Int] {
    [hunk.oldStart, hunk.oldCount, hunk.newStart, hunk.newCount]
}

/// A head line with a count of 0 on the old side (a new file).
@Test func a27_aHeadLineWithZeroOldCount() {
    let hunks = UnifiedDiff.parse("diff --git a/n.txt b/n.txt\nnew file mode 100644\n--- /dev/null\n+++ b/n.txt\n@@ -0,0 +1,2 @@\n+one\n+two\n")
    #expect(hunks.count == 1)
    #expect(hunks.first.map(a27Numbers) == [0, 0, 1, 2])
    #expect(hunks.first.map(a27Shape) == ["|1|+one", "|2|+two"])
    // A deleted file is the mirror: a count of 0 on the new side.
    let gone = UnifiedDiff.parse("@@ -1,2 +0,0 @@\n-one\n-two\n")
    #expect(gone.first.map(a27Numbers) == [1, 2, 0, 0])
    #expect(gone.first.map(a27Shape) == ["1||-one", "2||-two"])
}

/// Two files, each with a hunk, in one text.
@Test func a27_twoFilesInOneText() {
    let text = [
        "diff --git a/a.txt b/a.txt",
        "--- a/a.txt",
        "+++ b/a.txt",
        "@@ -1,1 +1,2 @@",
        " keep",
        "+added",
        "@@ -5,1 +6,1 @@",
        "-old",
        "+new",
        "diff --git a/b.txt b/b.txt",
        "--- a/b.txt",
        "+++ b/b.txt",
        "@@ -2,2 +2,2 @@",
        " same",
        "-gone",
        "+fresh",
    ].joined(separator: "\n")
    let hunks = UnifiedDiff.parse(text)
    #expect(hunks.count == 3)
    #expect(hunks.map(a27Numbers) == [[1, 1, 1, 2], [5, 1, 6, 1], [2, 2, 2, 2]])
    #expect(hunks[2].header == "@@ -2,2 +2,2 @@")
    #expect(hunks[2].lines.map(\.text) == ["same", "gone", "fresh"])
}

/// The last line of a hunk is a note, after the hunk has its counted lines.
@Test func a27_aHunkEndsWithANote() {
    let hunks = UnifiedDiff.parse("@@ -1,1 +1,1 @@\n a\n\\ No newline at end of file\n")
    #expect(hunks.count == 1)
    #expect(hunks.first.map(a27Shape) == ["1|1| a", "||\\No newline at end of file"])
    // The note is the last line and it counts for no side.
    #expect(hunks.first?.lines.last?.kind == .note)
}
