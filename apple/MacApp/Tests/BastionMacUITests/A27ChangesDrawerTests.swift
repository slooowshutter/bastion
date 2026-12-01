import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Acceptance tests of card A27: the body of the Changes drawer and the
// counts of the header. The rules are in the doc comments of
// `Review/ChangesDrawerView.swift`.

private typealias Look = Theme.Review

private let scoreFight = "web/lib/scoring/score-fight.ts"

/// The diff of `design/reference/v15-drawer-changes.png`, shortened.
private let referenceDiff = [
    "diff --git a/web/lib/scoring/score-fight.ts b/web/lib/scoring/score-fight.ts",
    "--- a/web/lib/scoring/score-fight.ts",
    "+++ b/web/lib/scoring/score-fight.ts",
    "@@ -6,5 +6,6 @@ export type ScoreMemberResult = {",
    "     currentValue: number;",
    "     rank: number;",
    "+    tiedWith: number;",
    "     hitGoal: boolean;",
    " };",
    " ",
    "@@ -13,3 +14,4 @@ export function competitionRank(value: number, values: number[]): number {",
    "+// Members with the same total share a rank. The next rank skips the tied places, so 1, 1, 3 (standard competition ranking).",
    " export function competitionRank(value: number, values: number[]): number {",
    "-    return values.filter((other) => other >= value).length;",
    "+    return values.filter((other) => other > value).length + 1;",
    " }",
    "\\ No newline at end of file",
    "",
].joined(separator: "\n")

private var reference: ChangesDrawerModel {
    var model = ChangesDrawerModel()
    model.files = [
        ChangedFile(path: "web/app/api/v1/fights/[id]/standings/route.ts", added: 2, removed: 1),
        ChangedFile(path: "web/lib/scoring/score-fight.test.ts", status: .added, added: 18, removed: 0),
        ChangedFile(path: scoreFight, added: 12, removed: 3),
    ]
    model.selectedPath = scoreFight
    model.hunks = UnifiedDiff.parse(referenceDiff)
    return model
}

@MainActor
private final class Bench {
    let view: ChangesDrawerView
    let seen = Seen<ChangesDrawerAction>()
    private var window: NSWindow?

    init(_ model: ChangesDrawerModel) {
        view = ChangesDrawerView(model: model)
        view.onAction = { [seen] in seen.actions.append($0) }
        window = host(view, size: drawerBodySize)
    }

    var diff: NSTableView? { find(view, ChangesID.diff) as? NSTableView }

    func set(_ change: (inout ChangesDrawerModel) -> Void) {
        var model = view.model
        change(&model)
        view.model = model
        view.layoutSubtreeIfNeeded()
    }
}

/// `color` over the ground of the diff (`bg`), as the picture has it.
private func onGround(_ color: NSColor) -> NSColor {
    let c = color.usingColorSpace(.sRGB) ?? color
    let g = Theme.Color.bg.usingColorSpace(.sRGB) ?? Theme.Color.bg
    func part(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x * c.alphaComponent + y * (1 - c.alphaComponent) }
    return NSColor(srgbRed: part(c.redComponent, g.redComponent), green: part(c.greenComponent, g.greenComponent), blue: part(c.blueComponent, g.blueComponent), alpha: 1)
}

@Test func a27_theRowsOfTheDiffAndTheirTargets() {
    let model = reference
    #expect(model.meta == "3 files")
    let rows = model.diffRows
    #expect(rows.count == 2 + 6 + 6)
    #expect(rows[0] == .hunk(header: "@@ -6,5 +6,6 @@ export type ScoreMemberResult = {", newStart: 6))
    #expect(rows[1] == .line(DiffLine(kind: .context, oldLine: 6, newLine: 6, text: "    currentValue: number;"), target: 6))
    #expect(rows[3] == .line(DiffLine(kind: .added, oldLine: nil, newLine: 8, text: "    tiedWith: number;"), target: 8))
    #expect(rows[7] == .hunk(header: "@@ -13,3 +14,4 @@ export function competitionRank(value: number, values: number[]): number {", newStart: 14))
    // A removed line opens the next line of the new side.
    #expect(rows[10] == .line(DiffLine(kind: .removed, oldLine: 14, newLine: nil, text: "    return values.filter((other) => other >= value).length;"), target: 16))
    #expect(rows[13] == .line(DiffLine(kind: .note, oldLine: nil, newLine: nil, text: "No newline at end of file"), target: nil))

    // A removed line with nothing after it: the line before. A hunk of removed lines only: its start, at least 1.
    var tail = ChangesDrawerModel()
    tail.selectedPath = "a"
    tail.hunks = UnifiedDiff.parse("@@ -1,3 +1,1 @@\n a\n-b\n-c\n@@ -9,2 +0,0 @@\n-x\n-y\n@@ -20,1 +17,0 @@\n-z\n")
    #expect(tail.diffRows.compactMap { row -> Int? in if case .line(_, let target) = row { return target } else { return nil } } == [1, 1, 1, 1, 1, 17])
    #expect(tail.diffRows[4] == .hunk(header: "@@ -9,2 +0,0 @@", newStart: 1))

    // A deleted file has nothing to open.
    var gone = ChangesDrawerModel()
    gone.files = [ChangedFile(path: "old.ts", status: .deleted, added: 0, removed: 2)]
    gone.selectedPath = "old.ts"
    gone.hunks = UnifiedDiff.parse("@@ -1,2 +0,0 @@\n-x\n-y\n")
    #expect(gone.meta == "1 file")
    #expect(gone.diffRows == [.hunk(header: "@@ -1,2 +0,0 @@", newStart: 1), .line(DiffLine(kind: .removed, oldLine: 1, newLine: nil, text: "x"), target: nil), .line(DiffLine(kind: .removed, oldLine: 2, newLine: nil, text: "y"), target: nil)])
    #expect(ChangesDrawerModel().meta == "0 files" && ChangesDrawerModel().diffRows.isEmpty)
}

@MainActor @Test func a27_theCountsOfTheHeader() throws {
    let counts = DiffCountView(added: 32, removed: 4)
    let window = host(counts, size: counts.intrinsicContentSize)
    _ = window
    #expect(text(counts, ChangesID.added) == "+32" && text(counts, ChangesID.removed) == "-4")
    #expect(textColor(counts, ChangesID.added) == Theme.Color.add && textColor(counts, ChangesID.removed) == Theme.Color.del)
    #expect((find(counts, ChangesID.added) as? NSTextField)?.font == Theme.Font.mono(Look.countSize))
    let added = try #require(find(counts, ChangesID.added)).frame
    let removed = try #require(find(counts, ChangesID.removed)).frame
    let space = ("  " as NSString).size(withAttributes: [.font: Theme.Font.mono(Look.countSize)]).width / 2
    #expect(abs(removed.minX - added.maxX - space) <= 1.5 && abs(counts.intrinsicContentSize.width - removed.maxX) <= 1.5 && added.minX <= 0.5)
    #expect(cutLabels(counts).isEmpty)
    let narrow = counts.intrinsicContentSize.width
    counts.added = 4_100
    counts.removed = 22_000
    #expect(text(counts, ChangesID.added) == "+4.1k" && text(counts, ChangesID.removed) == "-22k" && counts.intrinsicContentSize.width > narrow)
    #expect(counts.added == 4_100 && counts.removed == 22_000)
}

@MainActor @Test func a27_theDrawerOfTheReference() throws {
    let bench = Bench(reference)
    let view = bench.view

    // The list: three rows of the web's 32, the selected one on `hover` (card A921).
    let first = topFrame(try #require(find(view, ChangesID.file("web/app/api/v1/fights/[id]/standings/route.ts"))), in: view)
    let last = topFrame(try #require(find(view, ChangesID.file(scoreFight))), in: view)
    #expect(abs(first.minY) <= 0.5 && abs(first.height - Look.changeRowHeight) <= 0.5 && abs(last.minY - 2 * Look.changeRowHeight) <= 0.5)
    #expect(abs(first.minX - Look.listInset) <= 0.5 && abs(first.width - (drawerBodySize.width - 2 * Look.listInset)) <= 0.5)
    let rowText = shownText(find(view, ChangesID.file(scoreFight)))
    #expect(rowText.contains("score-fight.ts") && rowText.contains("web/lib/scoring") && rowText.contains("+12") && rowText.contains("-3"))
    let counts = topFrame(try #require(find(view, ChangesID.counts(scoreFight))), in: view)
    #expect(abs(counts.maxX - (drawerBodySize.width - Look.listInset - Look.rowPaddingX)) <= 1.5)
    #expect(shownText(find(view, ChangesID.counts("web/lib/scoring/score-fight.test.ts"))).contains("+18"))
    #expect(!isShown(view, ChangesID.empty) && !isShown(view, ChangesID.note) && !isShown(view, ChangesID.diffNote))

    // The diff: one row for each row of the model.
    let diff = try #require(bench.diff)
    #expect(diff.numberOfRows == 14 && diff.headerView == nil && diff.intercellSpacing.height == 0)
    // The web's diff: no line under a list that does not scroll, no space
    // above the first place, which is a line with its space under it.
    let top = 3 * Look.changeRowHeight + Look.changeListBottom
    let hunk = topFrame(try #require(find(view, ChangesID.diffRow(0))), in: view)
    let context = topFrame(try #require(find(view, ChangesID.diffRow(1))), in: view)
    let added = topFrame(try #require(find(view, ChangesID.diffRow(3))), in: view)
    #expect(abs(hunk.minY - top) <= 1 && abs(hunk.height - (Look.lineHeight + Look.placeBelow)) <= 0.5, "\(hunk) \(top)")
    #expect(abs(context.minY - hunk.maxY) <= 0.5 && abs(context.height - Look.lineHeight) <= 0.5 && abs(added.minY - context.minY - 2 * Look.lineHeight) <= 0.5)
    #expect(shownText(find(view, ChangesID.diffRow(0))).contains("export type ScoreMemberResult = {"), "the web names a hunk by its place")
    let addedText = shownText(find(view, ChangesID.diffRow(3)))
    #expect(addedText.contains("tiedWith: number;") && addedText.contains("8") && addedText.contains("+"))
    let removedText = shownText(find(view, ChangesID.diffRow(10)))
    #expect(removedText.contains("other >= value") && removedText.contains("14") && removedText.contains("\u{2212}"))
    #expect(shownText(find(view, ChangesID.diffRow(13))).contains("No newline at end of file"))
    // The long comment line makes the table wider than the drawer: it scrolls sideways.
    #expect(diff.frame.width > drawerBodySize.width + 100, "\(diff.frame)")

    let (page, size) = drawerPage(title: "Changes", meta: view.model.meta, body: view)
    let png = try shoot(page, size: size, as: "a27-changes.png")
    func pixel(_ rect: NSRect, dx: CGFloat) -> NSColor? {
        // 8 points from the page to the drawer, and the head of the drawer above the body.
        Snapshotter.color(in: png, at: NSPoint(x: 8 + dx, y: 8 + 48 + rect.midY))
    }
    #expect(close(pixel(last, dx: last.minX + 4), flat(Theme.Color.hover, over: Theme.Color.surface)), "the selected file, on the web's `press`")
    #expect(close(pixel(first, dx: first.maxX - 60), Theme.Color.surface))
    // The left edge of a row, before its first number: only the background.
    #expect(close(pixel(added, dx: 3), onGround(Look.addWash), tolerance: 4), "an added line is on the web's green wash")
    #expect(close(pixel(topFrame(try #require(find(view, ChangesID.diffRow(10))), in: view), dx: 3), onGround(Look.delWash), tolerance: 4))
    #expect(close(pixel(context, dx: 3), Theme.Color.bg), "the diff is on `bg`")
}

@MainActor @Test func a27_aClickSendsAnActionAndChangesNothing() throws {
    let bench = Bench(reference)
    let view = bench.view
    #expect(press(view, ChangesID.file("web/lib/scoring/score-fight.test.ts")))
    view.activateDiffRow(3)
    view.activateDiffRow(10)
    view.activateDiffRow(7)
    view.activateDiffRow(13)
    view.activateDiffRow(-1)
    view.activateDiffRow(99)
    #expect(
        bench.seen.actions == [
            .select("web/lib/scoring/score-fight.test.ts"), .openLine(path: scoreFight, line: 8), .openLine(path: scoreFight, line: 16), .openLine(path: scoreFight, line: 14),
        ])
    #expect(view.model == reference && bench.diff?.action != nil && bench.diff?.target != nil)

    bench.set { $0.selectedPath = nil }
    view.activateDiffRow(3)
    #expect(bench.seen.actions.count == 4)
}

@MainActor @Test func a27_theNotesAndTheEmptyDrawer() throws {
    var model = reference
    model.files.append(ChangedFile(path: "web/public/logo.png", status: .modified, binary: true))
    model.files.append(ChangedFile(path: "web/old/gone.ts", status: .deleted, added: 0, removed: 40))
    model.files.append(ChangedFile(path: "web/lib/rank.ts", oldPath: "web/lib/order.ts", status: .renamed, added: 0, removed: 0))
    model.selectedPath = "web/public/logo.png"
    model.hunks = []
    model.diffNote = "A binary file."
    model.note = "1 file is too large for the diff: data/big.bin"
    let bench = Bench(model)
    let view = bench.view
    #expect(shownText(find(view, ChangesID.counts("web/public/logo.png"))).contains("Binary"))
    // The web's words: the old name when the folder stayed.
    #expect(shownText(find(view, ChangesID.file("web/lib/rank.ts"))).contains("from order.ts"))
    #expect(text(view, ChangesID.note) == "1 file is too large for the diff: data/big.bin" && text(view, ChangesID.diffNote) == "A binary file.")
    #expect(bench.diff?.numberOfRows == 0)
    let note = topFrame(try #require(find(view, ChangesID.note)), in: view)
    #expect(abs(note.minY - 6 * Look.changeRowHeight) <= 0.5 && abs(note.height - Look.noteHeight) <= 0.5)
    let diffNote = topFrame(try #require(find(view, ChangesID.diffNote)), in: view)
    // The web's note in place of lines: at the left, `pt-2` under the list.
    #expect(abs(diffNote.minX - Look.placeLeft) <= 1 && abs(diffNote.minY - (note.maxY + Look.changeListBottom + Look.noteTop)) <= 1.5)
    let (page, size) = drawerPage(title: "Changes", meta: model.meta, body: view)
    try shoot(page, size: size, as: "a27-notes.png")

    // With hunks the note of the diff is a bar at the bottom.
    bench.set {
        $0.selectedPath = scoreFight
        $0.hunks = UnifiedDiff.parse(referenceDiff)
        $0.diffNote = "The diff is cut: the file changed too much."
    }
    let bar = topFrame(try #require(find(view, ChangesID.diffNote)), in: view)
    #expect(bar.maxY <= drawerBodySize.height + 0.5 && bar.minY >= drawerBodySize.height - Look.noteHeight - 0.5 && bench.diff?.numberOfRows == 14)

    bench.set {
        $0.files = []
        $0.selectedPath = nil
        $0.hunks = []
        $0.diffNote = ""
        $0.note = ""
        $0.emptyText = "No changes against origin/main."
    }
    #expect(isShown(view, ChangesID.empty) && text(view, ChangesID.empty) == "No changes against origin/main.")
    #expect(!isShown(view, ChangesID.diff) && !isShown(view, ChangesID.note) && !isShown(view, ChangesID.diffNote) && findAll(view, prefix: "changes.file.").isEmpty)
}

@MainActor @Test func a27_manyFilesScrollInTheirShareOfTheDrawer() throws {
    var model = reference
    model.files = (0..<300).map { ChangedFile(path: String(format: "src/file%03d.ts", $0), added: 1, removed: 1) }
    model.selectedPath = "src/file000.ts"
    let bench = Bench(model)
    let diff = try #require(bench.diff?.enclosingScrollView)
    let top = topFrame(diff, in: bench.view).minY
    #expect(abs(top - (drawerBodySize.height * Look.changeListMaxShare + Look.changeListBottom + 1)) <= 2, "\(top)")
    #expect(find(bench.view, ChangesID.file("src/file299.ts")) != nil)
}

@MainActor @Test func a27_aLargeDiffMakesOnlyTheRowsOnTheScreen() throws {
    var text = "@@ -1,20000 +1,20000 @@\n"
    for index in 0..<10_000 { text += "-old line \(index)\n+new line \(index)\n" }
    var model = reference
    model.hunks = UnifiedDiff.parse(text)
    let clock = ContinuousClock()
    var bench: Bench?
    let took = clock.measure { bench = Bench(model) }
    let view = try #require(bench).view
    #expect(try #require(bench).diff?.numberOfRows == 20_001)
    #expect(findAll(view, prefix: "changes.diffRow.").count < 120)
    #expect(took < .seconds(4), "\(took)")
}
