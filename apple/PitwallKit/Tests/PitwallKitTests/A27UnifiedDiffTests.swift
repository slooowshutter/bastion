import Foundation
import Testing

@testable import PitwallKit

// Acceptance tests of card A27, the pure part: `UnifiedDiff.parse` and
// `DiffCount`. The rules are in the doc comments of `Review/UnifiedDiff.swift`.

/// A real answer of `git diff -U3` with two hunks.
let a27SampleDiff = [
    "diff --git a/web/lib/scoring/score-fight.ts b/web/lib/scoring/score-fight.ts",
    "index 3b18e51..9d0c2aa 100644",
    "--- a/web/lib/scoring/score-fight.ts",
    "+++ b/web/lib/scoring/score-fight.ts",
    "@@ -6,5 +6,6 @@ export type ScoreMemberResult = {",
    "     currentValue: number;",
    "     rank: number;",
    "+    tiedWith: number;",
    "     hitGoal: boolean;",
    " };",
    // A line of context that is empty, with no space at all (some tools strip it).
    "",
    "@@ -13,4 +14,4 @@ export function competitionRank(value: number, values: number[]): number {",
    " export function competitionRank(value: number, values: number[]): number {",
    "-    return values.filter((other) => other >= value).length;",
    "+    return values.filter((other) => other > value).length + 1;",
    " }",
    " ",
    "",
].joined(separator: "\n")

/// The lines of a hunk as "<old>|<new>|<sign><text>".
private func shape(_ hunk: DiffHunk) -> [String] {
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

/// The four numbers of the head line.
private func numbers(_ hunk: DiffHunk) -> [Int] {
    [hunk.oldStart, hunk.oldCount, hunk.newStart, hunk.newCount]
}

@Test func a27_twoHunksWithTheirNumbers() {
    let hunks = UnifiedDiff.parse(a27SampleDiff)
    #expect(hunks.count == 2)
    guard hunks.count == 2 else { return }
    #expect(hunks[0].header == "@@ -6,5 +6,6 @@ export type ScoreMemberResult = {")
    #expect(numbers(hunks[0]) == [6, 5, 6, 6])
    #expect(
        shape(hunks[0]) == [
            "6|6|     currentValue: number;",
            "7|7|     rank: number;",
            "|8|+    tiedWith: number;",
            "8|9|     hitGoal: boolean;",
            "9|10| };",
            "10|11| ",
        ])
    #expect(numbers(hunks[1]) == [13, 4, 14, 4])
    #expect(
        shape(hunks[1]) == [
            "13|14| export function competitionRank(value: number, values: number[]): number {",
            "14||-    return values.filter((other) => other >= value).length;",
            "|15|+    return values.filter((other) => other > value).length + 1;",
            "15|16| }",
            "16|17| ",
        ])
}

@Test func a27_noHunk() {
    #expect(UnifiedDiff.parse("").isEmpty)
    #expect(UnifiedDiff.parse("diff --git a/logo.png b/logo.png\nindex 1a2b3c4..5d6e7f8 100644\nBinary files a/logo.png and b/logo.png differ\n").isEmpty)
    #expect(UnifiedDiff.parse("diff --git a/run.sh b/run.sh\nold mode 100644\nnew mode 100755\n").isEmpty)
    #expect(UnifiedDiff.parse("\\ No newline at end of file\n").isEmpty)
}

@Test func a27_countsThatTheHeadLineDoesNotWriteAreOne() {
    let hunks = UnifiedDiff.parse("--- a/a\n+++ b/a\n@@ -3 +3 @@\n-old\n+new\n")
    #expect(hunks.count == 1)
    #expect(hunks.first.map(numbers) == [3, 1, 3, 1])
    #expect(hunks.first.map(shape) == ["3||-old", "|3|+new"])
}

@Test func a27_aNewFileAndADeletedFile() {
    let new = UnifiedDiff.parse("diff --git a/n.txt b/n.txt\nnew file mode 100644\n--- /dev/null\n+++ b/n.txt\n@@ -0,0 +1,2 @@\n+one\n+two\n")
    #expect(new.first.map(shape) == ["|1|+one", "|2|+two"])
    let gone = UnifiedDiff.parse("--- a/n.txt\n+++ /dev/null\n@@ -1,2 +0,0 @@\n-one\n-two\n")
    #expect(gone.first.map(shape) == ["1||-one", "2||-two"])
}

@Test func a27_theNoteOfAMissingLineEnd() {
    let text = "@@ -1,2 +1,2 @@\n a\n-b\n\\ No newline at end of file\n+c\n\\ No newline at end of file\n"
    let hunks = UnifiedDiff.parse(text)
    #expect(hunks.first.map(shape) == ["1|1| a", "2||-b", "||\\No newline at end of file", "|2|+c", "||\\No newline at end of file"])
    #expect(hunks.first?.lines.last == DiffLine(kind: .note, oldLine: nil, newLine: nil, text: "No newline at end of file"))
}

@Test func a27_linesThatLookLikeHeadersInsideAHunkAreContent() {
    // A removed line "-- a" reads "--- a" in a diff, and an added "++ b" reads "+++ b".
    let text = "--- a/q.sql\n+++ b/q.sql\n@@ -1,2 +1,2 @@\n--- a\n+++ b\n @@ -9 +9 @@ not a head\n"
    let hunks = UnifiedDiff.parse(text)
    #expect(hunks.count == 1)
    #expect(hunks.first.map(shape) == ["1||--- a", "|1|+++ b", "2|2| @@ -9 +9 @@ not a head"])
}

@Test func a27_aCutDiffKeepsWhatCame() {
    // The host cut the text at a line end: the hunk says 5 lines and has 2.
    let cut = UnifiedDiff.parse("@@ -10,5 +10,5 @@ fn main() {\n a\n-b\n")
    #expect(cut.count == 1 && cut.first.map(shape) == ["10|10| a", "11||-b"])
    let headOnly = UnifiedDiff.parse("@@ -1,3 +1,3 @@\n")
    #expect(headOnly.count == 1 && headOnly.first?.lines.isEmpty == true)
    // A second file after a hunk that misses lines: the hunk ends there.
    let two = UnifiedDiff.parse("@@ -1,3 +1,3 @@\n a\ndiff --git a/x b/x\n@@ -5 +5 @@\n-x\n+y\n")
    #expect(two.map(shape) == [["1|1| a"], ["5||-x", "|5|+y"]])
    // A head line that is not one ends the hunk and starts none.
    let bad = UnifiedDiff.parse("@@ -1,3 +1,3 @@\n a\n@@ what @@\n b\n")
    #expect(bad.map(shape) == [["1|1| a"]])
}

@Test func a27_windowsLineEndsAreCutToo() {
    // "\r\n" is one Character in Swift: a split of the characters at "\n" finds no line here.
    let hunks = UnifiedDiff.parse("@@ -1,2 +1,2 @@\r\n-a\r\n+b\r\n c\rd\r\n")
    #expect(hunks.first?.header == "@@ -1,2 +1,2 @@")
    // A "\r" in the middle of a line stays.
    #expect(hunks.first.map(shape) == ["1||-a", "|1|+b", "2|2| c\rd"])
    // U+2028 and a form feed end no line.
    #expect(UnifiedDiff.parse("@@ -1 +1 @@\n-a\u{2028}b\u{0C}c\n+d\n").first.map(shape) == ["1||-a\u{2028}b\u{0C}c", "|1|+d"])
}

@Test func a27_compactCounts() {
    let cases: [(UInt64, String)] = [
        (0, "0"), (32, "32"), (999, "999"), (1_000, "1k"), (1_049, "1k"), (1_050, "1.1k"), (4_100, "4.1k"), (5_600, "5.6k"), (9_949, "9.9k"),
        (9_950, "10k"), (22_000, "22k"), (22_400, "22k"), (22_500, "23k"), (999_499, "999k"), (999_500, "1M"), (1_250_000, "1.3M"),
        (12_000_000, "12M"),
    ]
    for (count, text) in cases {
        #expect(DiffCount.compact(count) == text, "\(count)")
    }
    #expect(DiffCount.addedText(32) == "+32" && DiffCount.removedText(4) == "-4")
    #expect(DiffCount.addedText(4_100) == "+4.1k" && DiffCount.removedText(0) == "-0")
}
