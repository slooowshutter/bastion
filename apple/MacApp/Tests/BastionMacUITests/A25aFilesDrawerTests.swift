import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Acceptance tests of card A25a: the body of the Files drawer. The rules
// are in the doc comments of `Review/FilesDrawerView.swift`.

private typealias Look = Theme.Review

/// The files of `design/reference/v15-drawer-files.png`.
private let referenceFiles: [FileItem] = [
    FileItem(path: ".github/workflows/ci.yml", bytes: 900),
    FileItem(path: "AGENTS.md", bytes: 4_000),
    FileItem(path: "FitFight/App.swift", bytes: 2_000),
    FileItem(path: "docs/README.md", bytes: 800),
    FileItem(path: "supabase/config.toml", bytes: 300),
    FileItem(path: "web/app/api/v1/fights/[id]/standings/route.ts", state: .modified, bytes: 1_800),
    FileItem(path: "web/lib/http.ts", bytes: 700),
    FileItem(path: "web/lib/scoring/civil-day.ts", bytes: 600),
    FileItem(path: "web/lib/scoring/score-fight.test.ts", state: .modified, bytes: 2_400),
    FileItem(path: "web/lib/scoring/score-fight.ts", state: .modified, bytes: 3_100),
    FileItem(path: "web/lib/supabase/client.ts", bytes: 500),
    FileItem(path: "web/lib/types/database.ts", bytes: 9_000),
    FileItem(path: "web/package.json", bytes: 1_200),
]

private let referenceExpanded: Set<String> = [
    "web", "web/app", "web/app/api", "web/app/api/v1", "web/app/api/v1/fights", "web/app/api/v1/fights/[id]",
    "web/app/api/v1/fights/[id]/standings", "web/lib", "web/lib/scoring", "web/lib/types",
]

private let scoreFight = "web/lib/scoring/score-fight.ts"

private var referenceModel: FilesDrawerModel {
    FilesDrawerModel.make(items: referenceFiles, expanded: referenceExpanded, filter: "", selectedPath: scoreFight, cut: false, skippedNames: 0)
}

@MainActor
private final class Bench {
    let view: FilesDrawerView
    let seen = Seen<FilesDrawerAction>()
    private var window: NSWindow?

    init(_ model: FilesDrawerModel) {
        view = FilesDrawerView(model: model)
        view.onAction = { [seen] in seen.actions.append($0) }
        window = host(view, size: drawerBodySize)
    }

    var table: NSTableView? { find(view, FilesID.table) as? NSTableView }

    func set(_ model: FilesDrawerModel) {
        view.model = model
        view.layoutSubtreeIfNeeded()
    }
}

@Test func a25a_theModelOfAList() {
    let model = referenceModel
    #expect(model.rows == FileTree.rows(referenceFiles, expanded: referenceExpanded) && model.rows.count == 23)
    #expect(model.selectedPath == scoreFight && model.note.isEmpty && model.emptyText.isEmpty)

    let filtered = FilesDrawerModel.make(items: referenceFiles, expanded: referenceExpanded, filter: " score ", selectedPath: nil, cut: false, skippedNames: 0)
    #expect(filtered.rows == FileTree.filtered(referenceFiles, query: " score ") && filtered.rows.count == 2 && filtered.emptyText.isEmpty)

    let none = FilesDrawerModel.make(items: referenceFiles, expanded: [], filter: " zzz ", selectedPath: nil, cut: false, skippedNames: 0)
    #expect(none.rows.isEmpty && none.emptyText == "No file fits \"zzz\".")
    let empty = FilesDrawerModel.make(items: [], expanded: [], filter: "zzz", selectedPath: nil, cut: false, skippedNames: 0)
    #expect(empty.rows.isEmpty && empty.emptyText == "No files.")
    // Only spaces: the tree.
    #expect(FilesDrawerModel.make(items: referenceFiles, expanded: [], filter: "  ", selectedPath: nil, cut: false, skippedNames: 0).rows.count == 6)

    func note(_ cut: Bool, _ skipped: Int) -> String {
        FilesDrawerModel.make(items: referenceFiles, expanded: [], filter: "", selectedPath: nil, cut: cut, skippedNames: skipped).note
    }
    #expect(note(true, 0) == "The list is cut: this folder has too many files.")
    #expect(note(false, 1) == "1 name is not valid UTF-8 and is not listed.")
    #expect(note(true, 3) == "The list is cut: this folder has too many files. 3 names are not valid UTF-8 and are not listed.")
}

@MainActor @Test func a25a_theColorsOfTheStates() {
    // Card A921: the web's tree (A915): a file in `text`, the web's green, red and `mute`.
    #expect(FilesDrawerView.color(for: .clean) == Theme.Color.text)
    #expect(FilesDrawerView.color(for: .modified) == Theme.Color.amber && FilesDrawerView.color(for: .renamed) == Theme.Color.amber)
    #expect(FilesDrawerView.color(for: .added) == Look.green && FilesDrawerView.color(for: .untracked) == Look.green)
    #expect(FilesDrawerView.color(for: .deleted) == Look.red && FilesDrawerView.color(for: .conflict) == Look.red)
    #expect(FilesDrawerView.color(for: .ignored) == Look.mute)
}

@MainActor @Test func a25a_theDrawerOfTheReference() throws {
    let bench = Bench(referenceModel)
    let view = bench.view
    let table = try #require(bench.table)
    #expect(table.numberOfRows == 23 && abs(table.rowHeight - Look.treeRowHeight) < 0.01 && table.headerView == nil)
    #expect(table.intercellSpacing.height == 0)

    // Every row fits in the drawer of the reference: all of them have a view.
    let shown = shownText(view)
    for name in [".github", "FitFight", "docs", "supabase", "web", "app", "api", "v1", "fights", "[id]", "standings", "route.ts", "lib", "scoring", "civil-day.ts", "score-fight.test.ts", "score-fight.ts", "types", "database.ts", "http.ts", "package.json", "AGENTS.md"] {
        #expect(shown.contains(name), "\(name)")
    }
    #expect(findAll(view, prefix: "files.row.").count == 23)
    #expect(!isShown(view, FilesID.empty) && !isShown(view, FilesID.note))
    #expect((find(view, FilesID.filter) as? NSTextField)?.placeholderString == "Filter files" || (find(view, FilesID.filter) as? NSTextField)?.placeholderAttributedString?.string == "Filter files")

    // The changed files are amber, with their mark (card A921: the web's
    // dot, which says the state as its tooltip). The open file is `text`.
    let route = "web/app/api/v1/fights/[id]/standings/route.ts"
    #expect(textColor(view, FilesID.name(route)) == Theme.Color.amber && find(view, FilesID.mark(route))?.toolTip == "Modified")
    #expect(textColor(view, FilesID.name(scoreFight)) == Theme.Color.text && find(view, FilesID.mark(scoreFight))?.toolTip == "Modified")
    #expect(textColor(view, FilesID.name("web/lib/http.ts")) == Theme.Color.text && find(view, FilesID.mark("web/lib/http.ts")) == nil)
    #expect(textColor(view, FilesID.name("web")) == Theme.Color.soft)

    // The indent (the web's `12 + depth × 16`), then the chevron and its gap.
    let lead = Look.chevron + Look.rowGap
    func nameX(_ id: String) throws -> CGFloat {
        topFrame(try #require(find(view, FilesID.name(id))), in: view).minX
    }
    let top = try nameX("web")
    #expect(abs(top - (Look.listInset + Look.treeIndentBase + lead)) <= 2.5, "\(top)")
    #expect(abs(try nameX("web/lib") - top - Look.treeIndentStep) <= 0.5)
    // A file's glyph is a point wider than a folder's chevron (the web's 15 and 14).
    #expect(abs(try nameX(scoreFight) - top - 3 * Look.treeIndentStep) <= 1.5)
    #expect(abs(try nameX("AGENTS.md") - top) <= 1.5, "a file starts where a folder does")

    // The rows are 28 apart, the first one under the filter.
    let first = topFrame(try #require(find(view, FilesID.row(".github"))), in: view)
    let second = topFrame(try #require(find(view, FilesID.row("FitFight"))), in: view)
    #expect(abs(first.minY - (Look.filterHeight + Look.filterBottom)) <= 0.5 && abs(second.minY - first.minY - Look.treeRowHeight) <= 0.5)
    #expect(abs(first.minX - Look.listInset) <= 0.5 && abs(first.width - (drawerBodySize.width - 2 * Look.listInset)) <= 0.5)
    // The mark ends `rowPaddingX` from the right edge of its row.
    let mark = topFrame(try #require(find(view, FilesID.mark(route))), in: view)
    #expect(abs(mark.maxX - (drawerBodySize.width - Look.listInset - Look.rowPaddingX)) <= 2.5, "\(mark)")
    #expect(cutLabels(view).isEmpty, "\(cutLabels(view))")

    let (page, size) = drawerPage(title: "Files", meta: "fitfight", body: view)
    let png = try shoot(page, size: size, as: "a25a-files.png")
    // The open file has `hover` behind it.
    let selected = topFrame(try #require(find(view, FilesID.row(scoreFight))), in: page)
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: selected.maxX - 40, y: selected.midY)), flat(Theme.Color.hover, over: Theme.Color.surface)))
    let plain = topFrame(try #require(find(view, FilesID.row("web/lib/http.ts"))), in: page)
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: plain.maxX - 40, y: plain.midY)), Theme.Color.surface))
}

@MainActor @Test func a25a_aClickSendsAnActionAndChangesNothing() throws {
    let bench = Bench(referenceModel)
    let rows = bench.view.model.rows
    let web = try #require(rows.firstIndex { $0.id == "web" })
    let file = try #require(rows.firstIndex { $0.id == "web/lib/http.ts" })
    bench.view.activate(row: web)
    bench.view.activate(row: file)
    bench.view.activate(row: -1)
    bench.view.activate(row: rows.count)
    #expect(bench.seen.actions == [.toggleFolder("web"), .open("web/lib/http.ts")])
    #expect(bench.view.model == referenceModel && bench.table?.numberOfRows == 23)
    // The table calls it: it has a target and an action.
    #expect(bench.table?.action != nil && bench.table?.target != nil)
}

@MainActor @Test func a25a_theFilterSendsItsTextAndKeepsIt() throws {
    let bench = Bench(referenceModel)
    #expect(type(bench.view, FilesID.filter, "score"))
    #expect(bench.seen.actions.contains(.filterChanged("score")))
    bench.seen.actions.removeAll()

    // The owner answers with the list of the filter: the text stays, nothing is sent.
    bench.set(FilesDrawerModel.make(items: referenceFiles, expanded: referenceExpanded, filter: "score", selectedPath: nil, cut: false, skippedNames: 0))
    #expect(bench.seen.actions.isEmpty && text(bench.view, FilesID.filter) == "score")
    #expect(bench.table?.numberOfRows == 2)
    #expect(text(bench.view, FilesID.name(scoreFight)) == "score-fight.ts" && text(bench.view, FilesID.dir(scoreFight)) == "web/lib/scoring")
    #expect(textColor(bench.view, FilesID.dir(scoreFight)) == Look.mute && textColor(bench.view, FilesID.name(scoreFight)) == Theme.Color.amber)
    // A row of the filter has no indent: its name starts where a name of the top of the tree starts.
    let name = topFrame(try #require(find(bench.view, FilesID.name(scoreFight))), in: bench.view)
    let dir = topFrame(try #require(find(bench.view, FilesID.dir(scoreFight))), in: bench.view)
    #expect(abs(dir.minX - name.maxX - Look.rowGap) <= 2.5 && !isCut(bench.view, FilesID.name(scoreFight)))
    bench.view.activate(row: 0)
    #expect(bench.seen.actions == [.open(scoreFight)])
    let (page, size) = drawerPage(title: "Files", meta: "fitfight", body: bench.view)
    try shoot(page, size: size, as: "a25a-filter.png")
}

@MainActor @Test func a25a_theNoteAndTheEmptyText() throws {
    let bench = Bench(FilesDrawerModel.make(items: referenceFiles, expanded: [], filter: "", selectedPath: nil, cut: true, skippedNames: 2))
    #expect(isShown(bench.view, FilesID.note) && text(bench.view, FilesID.note)?.hasPrefix("The list is cut") == true)
    let note = topFrame(try #require(find(bench.view, FilesID.note)), in: bench.view)
    #expect(abs(note.maxY - drawerBodySize.height) <= 0.5 && abs(note.height - Look.noteHeight) <= 0.5)
    #expect(!isShown(bench.view, FilesID.empty))

    bench.set(FilesDrawerModel.make(items: referenceFiles, expanded: [], filter: "zzz", selectedPath: nil, cut: false, skippedNames: 0))
    #expect(isShown(bench.view, FilesID.empty) && text(bench.view, FilesID.empty) == "No file fits \"zzz\"." && !isShown(bench.view, FilesID.note))
    #expect(!isShown(bench.view, FilesID.table))
    // The web's `Quiet`: centred, a little above the middle of the room under the filter.
    let empty = topFrame(try #require(find(bench.view, FilesID.empty)), in: bench.view)
    let room = drawerBodySize.height - Look.filterHeight - Look.filterBottom
    #expect(abs(empty.midX - drawerBodySize.width / 2) <= 1 && empty.minY > Look.filterHeight + Look.filterBottom + room / 4 && empty.maxY < drawerBodySize.height / 2 + Look.filterHeight)

    bench.set(referenceModel)
    #expect(!isShown(bench.view, FilesID.empty) && isShown(bench.view, FilesID.table))
}

@MainActor @Test func a25a_aTreeOfTwoHundredThousandRowsMakesOnlyTheViewsOnTheScreen() throws {
    var model = FilesDrawerModel()
    model.rows = (0..<200_000).map { FileTreeRow(id: "src/file\($0).rs", kind: .file, name: "file\($0).rs", depth: 1) }
    let clock = ContinuousClock()
    var bench: Bench?
    let took = clock.measure { bench = Bench(model) }
    let view = try #require(bench).view
    #expect(try #require(bench).table?.numberOfRows == 200_000)
    #expect(findAll(view, prefix: "files.row.").count < 100)
    #expect(took < .seconds(3), "\(took)")
    #expect(text(view, FilesID.name("src/file0.rs")) == "file0.rs")
}
