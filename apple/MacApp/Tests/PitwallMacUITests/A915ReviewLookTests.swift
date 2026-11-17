import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A915: in the dock window, Changes, Files and Checks wear the
// web's look (`Theme.Review.Web`, `v11-graphite-dock.tsx`), and design 15's
// drawers draw byte for byte as before. The window is the fixture's
// (`A905Scene`), never on the screen. A table there never runs its own loop
// of a click, so a click on a row is what its action does with it: the row
// under the point (`row(at:)`, its `clickedRow`), then `activateDiffRow` or
// `activate(row:)`, as the views document.

private let scoreFight = Fixture.reviewFile
private let scoreTest = "web/lib/scoring/score-fight.test.ts"
private let route = "web/app/api/v1/fights/[id]/standings/route.ts"

/// The review of a scene: the body of each drawer's tab.
@MainActor
private struct A915Review {
    let scene: A905Scene
    let review: ReviewController

    init(_ scene: A905Scene) throws {
        self.scene = scene
        review = try #require(scene.controller.review)
    }

    func body<View: NSView>(_ kind: DrawerKind, as type: View.Type) throws -> View {
        let tab = try #require(scene.dock.panel(DockReviewHost.panelID(kind))?.view as? DockReviewView)
        return try #require(tab.body as? View)
    }

    /// Brings the tab of `kind` in front with a click on it.
    func show(_ kind: DrawerKind) throws {
        try A905Pointer(window: scene.window).click(at: scene.tab(DockReviewHost.panelID(kind)), in: scene.dock)
        scene.root.layoutSubtreeIfNeeded()
    }

    /// The color of the pixel at `point` of `view`, in a PNG of the window.
    func color(in png: Data, of view: NSView, at point: CGPoint) throws -> NSColor {
        try #require(Snapshotter.color(in: png, at: view.convert(point, to: scene.root)))
    }
}

/// The row of the table under `point` of `view`, as the table's
/// `clickedRow` is for a click there.
@MainActor
private func clickedRow(at point: CGPoint, in view: NSView, table: NSView?) throws -> Int {
    let table = try #require(table as? NSTableView)
    return table.row(at: table.convert(point, from: view))
}

/// `color` at the share `alpha` over `ground`, as a wash over it draws.
private func over(_ color: NSColor, _ alpha: CGFloat, _ ground: NSColor) -> NSColor {
    Theme.mix(color.withAlphaComponent(1), ground, alpha)
}

/// The text color of the first run of a label.
@MainActor
private func textColor(_ view: NSView?) -> NSColor? {
    guard let field = view as? NSTextField else { return nil }
    let text = field.attributedStringValue
    return text.length > 0 ? text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor : field.textColor
}

/// FNV-1a, 64 bits: the print of a picture, to compare it with one taken before.
private func a915Print(_ data: Data) -> UInt64 {
    data.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
}

/// The prints of `PitwallApp --fixture --screenshot <file> --drawer <kind>`,
/// taken before this card changed the drawers (`/tmp/a915-shots/before/`).
private let design15Prints: [DrawerKind: UInt64] = [
    .files: 0x7e09_3769_20d9_0b67,
    .changes: 0x3c8d_7bbe_ee74_ed89,
    .checks: 0x36d1_5ec5_7f39_e84b,
]

@MainActor @Test(arguments: [DrawerKind.files, .changes, .checks])
func a915_withNoStyleEachDrawerOfDesign15DrawsAsBefore(_ kind: DrawerKind) throws {
    #expect(Theme.style == nil && !Theme.Review.Web.isOn, "no dock window is alive: design 15's look")
    let fixture = try Fixture.chatWindow(drawer: kind)
    let size = Theme.Metric.referenceSize
    // As `PitwallApp --screenshot` draws it: in a window that never shows.
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true)
    window.contentView = fixture.shell
    let png = try Snapshotter.png(of: fixture.shell, size: size)
    try png.write(to: shotsDir.appendingPathComponent("a915-design15-\(kind.rawValue).png"))
    #expect(a915Print(png) == design15Prints[kind], "design 15 with the \(kind.rawValue) drawer is not the picture of before")
}

@MainActor @Test func a915_aChangedFileShowsItsNameFolderAndCountsAndTheSelectedOneIsOnPress() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = try A915Review(scene)
    let look = Theme.Review.Web.self
    let graphite = StyleTokens.of("graphite")
    let changes = try dock.body(.changes, as: ChangesDrawerView.self)
    let png = try scene.png()

    let rows: [(path: String, name: String, folder: String, added: String, removed: String)] = [
        (route, "route.ts", "web/app/api/v1/fights/[id]/standings", "+2", "-1"),
        (scoreTest, "score-fight.test.ts", "web/lib/scoring", "+18", "-0"),
        (scoreFight, "score-fight.ts", "web/lib/scoring", "+12", "-3"),
    ]
    for (index, row) in rows.enumerated() {
        let view = try #require(find(changes, ChangesID.file(row.path)))
        // The web's row: `h-8`, in a list `px-2`, one under the other.
        let frame = topFrame(view, in: changes)
        #expect(frame.minX == look.listInset && frame.height == look.changeRowHeight && frame.minY == CGFloat(index) * look.changeRowHeight)
        let shown = labels(view)
        #expect(shown.contains(row.name) && shown.contains(row.folder), "\(shown)")
        let counts = try #require(find(view, ChangesID.counts(row.path)))
        #expect(text(counts, ChangesID.added) == row.added && text(counts, ChangesID.removed) == row.removed)
        // The minus is drawn as the web writes it.
        let minus = try #require(find(counts, ChangesID.removed) as? NSTextField)
        #expect(minus.cell?.attributedStringValue.string == row.removed.replacingOccurrences(of: "-", with: "\u{2212}"))
        #expect(close(textColor(find(counts, ChangesID.added)), look.green) && close(textColor(minus), look.red))
        // The name in `text` when selected, else `soft`; the folder in the web's `mute`.
        let name = view.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == row.name }
        let folder = view.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == row.folder }
        #expect(close(textColor(name), row.path == scoreFight ? Theme.Color.text : Theme.Color.soft))
        #expect(close(textColor(folder), look.mute))
        // The glyph of the file, as the web's `FileGlyph`.
        #expect(view.subviews.contains { ($0 as? ReviewGlyphView)?.glyph == .code })
    }

    // The selected file on `press`, the others on the panel's ground.
    let selected = try #require(find(changes, ChangesID.file(scoreFight)))
    let other = try #require(find(changes, ChangesID.file(route)))
    let point = CGPoint(x: 4, y: look.changeRowHeight / 2)
    #expect(close(try dock.color(in: png, of: selected, at: point), over(graphite.text.color(), CGFloat(graphite.pressAlpha), graphite.frame.color())))
    #expect(close(try dock.color(in: png, of: other, at: point), graphite.frame.color()))
    try png.write(to: shotsDir.appendingPathComponent("a915-graphite-changes.png"))
}

@MainActor @Test func a915_anAddedLineIsOnTheGreenWashAndAClickOnALineStillOpensTheFileAtItsLine() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = try A915Review(scene)
    let look = Theme.Review.Web.self
    let work = StyleTokens.of("graphite").work.color()
    let changes = try dock.body(.changes, as: ChangesDrawerView.self)
    let rows = changes.model.diffRows
    func index(_ kind: DiffLine.Kind, _ text: String) throws -> Int {
        try #require(rows.firstIndex {
            if case .line(let line, _) = $0 { return line.kind == kind && line.text.contains(text) }
            return false
        })
    }
    let added = try index(.added, "tiedWith: number;")
    let removed = try index(.removed, "other >= value")
    let context = try index(.context, "rank: number;")
    let png = try scene.png()

    // The web's line: its number, its mark, the code; on its wash.
    let addedRow = try #require(find(changes, ChangesID.diffRow(added)))
    #expect(labels(addedRow).contains("8") && labels(addedRow).contains("+"))
    #expect(shownText(addedRow).contains("tiedWith: number;"))
    #expect(addedRow.frame.height == look.lineHeight)
    let left = CGPoint(x: 2, y: look.lineHeight / 2)
    #expect(close(try dock.color(in: png, of: addedRow, at: left), over(look.green, 0.085, work)))
    let removedRow = try #require(find(changes, ChangesID.diffRow(removed)))
    #expect(labels(removedRow).contains("\u{2212}") && labels(removedRow).contains("12"), "a removed line shows its old number")
    #expect(close(try dock.color(in: png, of: removedRow, at: left), over(look.red, 0.09, work)))
    #expect(close(try dock.color(in: png, of: try #require(find(changes, ChangesID.diffRow(context))), at: left), work))
    // A hunk's head names its place, as the web writes it.
    #expect(shownText(find(changes, ChangesID.diffRow(0))) == "export type ScoreMemberResult = {")

    // A real click on the added line opens score-fight.ts at its line 8, as a tab with the chats.
    var seen: [ChangesDrawerAction] = []
    let send = changes.onAction
    changes.onAction = { action in
        seen.append(action)
        send?(action)
    }
    let code = CGPoint(x: look.numberWidth + look.signWidth + 24, y: look.lineHeight / 2)
    let clicked = try clickedRow(at: code, in: addedRow, table: find(changes, ChangesID.diff))
    #expect(clicked == added)
    changes.activateDiffRow(clicked)
    scene.root.layoutSubtreeIfNeeded()
    #expect(seen == [.openLine(path: scoreFight, line: 8)])
    let file = DockReviewHost.filePanelID(scoreFight)
    #expect(scene.dock.model.group(holding: file)?.active == file)
    #expect(scene.dock.panel(file)?.view is EditorView)
}

@MainActor @Test func a915_theTreeFoldsAndUnfoldsAFolderAndAChangedFileShowsItsMark() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = try A915Review(scene)
    let look = Theme.Review.Web.self
    try dock.show(.files)
    let files = try dock.body(.files, as: FilesDrawerView.self)
    let folder = "web/lib/scoring"
    func row(_ id: String) throws -> NSView { try #require(find(files, FilesID.row(id))) }
    func chevron(_ id: String) throws -> ReviewGlyph? { (try row(id)).subviews.compactMap { $0 as? ReviewGlyphView }.first?.glyph }

    // The web's rows: `h-7`, a folder with its chevron, a file `16` further in per depth.
    #expect(try row(folder).frame.height == look.treeRowHeight)
    #expect(try chevron(folder) == .chevronDown)
    let folderName = try #require(find(files, FilesID.name(folder)))
    let fileName = try #require(find(files, FilesID.name(scoreFight)))
    #expect(topFrame(fileName, in: files).minX - topFrame(folderName, in: files).minX == look.treeIndentStep + look.glyph - look.chevron)

    // A changed file: its name in its state's color and its dot at the right; a clean one has none.
    let mark = try #require(find(files, FilesID.mark(scoreTest)) as? ReviewGlyphView)
    #expect(isShown(files, FilesID.mark(scoreTest)) && mark.glyph == .dot && close(mark.color, Theme.Color.amber))
    #expect(close(textColor(find(files, FilesID.name(scoreTest))), Theme.Color.amber))
    #expect(abs(topFrame(mark, in: try row(scoreTest)).maxX - ((try row(scoreTest)).bounds.width - look.rowPaddingX)) < 0.5)
    #expect(find(files, FilesID.mark("web/lib/scoring/civil-day.ts")) == nil)
    // The open file in `text`, on `press`.
    #expect(close(textColor(fileName), Theme.Color.text))
    let graphite = StyleTokens.of("graphite")
    let png = try scene.png()
    #expect(close(try dock.color(in: png, of: try row(scoreFight), at: CGPoint(x: 3, y: 14)), over(graphite.text.color(), CGFloat(graphite.pressAlpha), graphite.frame.color())))

    // A click folds the folder: its files go, its chevron turns; a second click unfolds it.
    func clickFolder() throws {
        let middle = CGPoint(x: 60, y: look.treeRowHeight / 2)
        let clicked = try clickedRow(at: middle, in: try row(folder), table: find(files, FilesID.table))
        #expect(files.model.rows[clicked].id == folder)
        files.activate(row: clicked)
        scene.root.layoutSubtreeIfNeeded()
    }
    try clickFolder()
    #expect(!files.model.rows.contains { $0.id == scoreFight })
    #expect(try chevron(folder) == .chevronRight)
    try clickFolder()
    #expect(files.model.rows.contains { $0.id == scoreFight })
    #expect(try chevron(folder) == .chevronDown)
    #expect(isShown(files, FilesID.mark(scoreFight)))

    // The filter, as the web's search field: its list shows each file with its folder after it.
    #expect(type(files, FilesID.filter, "score"))
    scene.root.layoutSubtreeIfNeeded()
    #expect(Set(files.model.rows.map(\.id)) == [scoreTest, scoreFight])
    #expect(text(files, FilesID.dir(scoreFight)) == "web/lib/scoring" && isShown(files, FilesID.dir(scoreFight)))
    #expect(close(textColor(find(files, FilesID.dir(scoreFight))), look.mute))
    try scene.png().write(to: shotsDir.appendingPathComponent("a915-graphite-files-filter.png"))
}

@MainActor @Test func a915_eachCheckOfTheSampleShowsItsMarkAndName() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = try A915Review(scene)
    let look = Theme.Review.Web.self
    try dock.show(.checks)
    let checks = try dock.body(.checks, as: ChecksDrawerView.self)
    let png = try scene.png()
    let sample: [(String, CheckInfo.State)] = [
        ("Bugbot review", .skipped), ("Database tests", .passed), ("Typecheck", .passed), ("Web tests", .passed), ("iOS simulator build", .pending),
    ]
    for (name, state) in sample {
        #expect(isShown(checks, ChecksID.row(name)), "\(name)")
        #expect(text(checks, ChecksID.name(name)) == name && isShown(checks, ChecksID.name(name)))
        #expect((try #require(find(checks, ChecksID.row(name)))).frame.height == look.checkRowHeight)
        let mark = try #require(find(checks, ChecksID.mark(name)))
        #expect(isShown(checks, ChecksID.mark(name)) && mark.accessibilityLabel() == state.word)
        // The word says what the mark alone does not: "Running", "Skipped".
        let word = try #require(find(checks, ChecksID.word(name)) as? NSTextField)
        #expect(word.stringValue == state.word)
        #expect(word.isHidden == (state == .passed))
        if state != .passed { #expect(word.cell?.attributedStringValue.string == state.word.prefix(1).uppercased() + state.word.dropFirst()) }
        // A passed check's mark is drawn in the web's green, a skipped one's in its `faint`.
        if state == .passed || state == .skipped {
            let tone = state == .passed ? look.green : look.faint
            let found = stride(from: 1, to: look.checkSlot, by: 1).contains { x in
                stride(from: 1, to: look.checkSlot, by: 1).contains { y in
                    close((try? dock.color(in: png, of: mark, at: CGPoint(x: x, y: y))), tone, tolerance: 12)
                }
            }
            #expect(found, "the mark of \(name) is drawn")
        }
    }
}

@MainActor @Test func a915_aHintIsTheWebsQuietATitleInSoftAndALineUnderItCentred() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = try A915Review(scene)
    let look = Theme.Review.Web.self

    // No workspace: the title alone, and its button under it.
    dock.review.selection = { nil }
    dock.review.changed()
    scene.root.layoutSubtreeIfNeeded()
    let hint = try dock.body(.changes, as: DrawerHintView.self)
    let title = try #require(find(hint, ReviewID.hintText) as? NSTextField)
    let button = try #require(find(hint, ReviewID.hintButton))
    #expect(title.stringValue == "No workspace is open.")
    #expect(close(title.textColor, Theme.Color.soft) && title.font?.pointSize == look.quietTitleSize && title.alignment == .center)
    #expect(abs(title.frame.midX - hint.bounds.midX) <= 1 && abs(button.frame.midX - hint.bounds.midX) <= 1)
    #expect(button.frame.minY == title.frame.maxY + look.buttonTop && button.frame.height == look.buttonHeight)
    #expect(find(hint, DrawerHintView.detailID)?.isHidden == true)
    try scene.png().write(to: shotsDir.appendingPathComponent("a915-graphite-hint.png"))

    // A plain folder: the title, and the rest of the hint as the line under it.
    let plain = DrawerHintView()
    plain.frame = NSRect(x: 0, y: 0, width: 400, height: 600)
    plain.show(text: "This project is a plain folder, with no git: there is nothing to compare.", button: "Show its files", action: nil)
    plain.layoutSubtreeIfNeeded()
    let plainTitle = try #require(find(plain, ReviewID.hintText) as? NSTextField)
    let detail = try #require(find(plain, DrawerHintView.detailID) as? NSTextField)
    #expect(plainTitle.stringValue == "This project is a plain folder, with no git.")
    #expect(detail.stringValue == "There is nothing to compare." && !detail.isHidden)
    #expect(close(textColor(detail), look.mute))
    #expect(detail.frame.minY == plainTitle.frame.maxY + look.quietGap)
    #expect(abs(detail.frame.midX - 200) <= 1 && abs(plainTitle.frame.midX - 200) <= 1)
    #expect(DrawerHintView.quietParts("The files were not read: no connection to this host") == ("The files were not read.", "No connection to this host"))
    #expect(DrawerHintView.quietParts("This branch has no pull request. Pull requests are made on GitHub.") == ("This branch has no pull request.", "Pull requests are made on GitHub."))

    // No changes against main: the empty text as the title, centred.
    var model = ChangesDrawerModel()
    model.emptyText = "No changes against origin/main."
    let empty = ChangesDrawerView(model: model)
    empty.frame = NSRect(x: 0, y: 0, width: 400, height: 600)
    empty.layoutSubtreeIfNeeded()
    let emptyTitle = try #require(find(empty, ChangesID.empty) as? NSTextField)
    #expect(isShown(empty, ChangesID.empty) && emptyTitle.stringValue == "No changes against origin/main.")
    #expect(close(emptyTitle.textColor, Theme.Color.soft) && abs(emptyTitle.frame.midX - 200) <= 1)

    // The two, side by side on the panel's ground, for the eye.
    let ground = TopDownView(frame: NSRect(x: 0, y: 0, width: 816, height: 600))
    ground.wantsLayer = true
    ground.layer?.backgroundColor = Theme.Color.surface.cgColor
    plain.frame.origin = .zero
    empty.frame.origin = CGPoint(x: 416, y: 0)
    ground.addSubview(plain)
    ground.addSubview(empty)
    try Snapshotter.png(of: ground, size: ground.bounds.size).write(to: shotsDir.appendingPathComponent("a915-graphite-quiet.png"))
}

@MainActor @Test(arguments: ["graphite", "cursor", "clay"])
func a915_picturesOfChangesFilesAndChecksInFront(_ theme: String) throws {
    let scene = try A905Scene(theme: theme)
    defer { scene.finish() }
    let dock = try A915Review(scene)
    #expect(Theme.Review.Web.isOn)
    try scene.png().write(to: shotsDir.appendingPathComponent("a915-\(theme)-changes.png"))
    try dock.show(.files)
    #expect(try dock.body(.files, as: FilesDrawerView.self).window === scene.window)
    try scene.png().write(to: shotsDir.appendingPathComponent("a915-\(theme)-files.png"))
    try dock.show(.checks)
    #expect(try dock.body(.checks, as: ChecksDrawerView.self).window === scene.window)
    try scene.png().write(to: shotsDir.appendingPathComponent("a915-\(theme)-checks.png"))
}
