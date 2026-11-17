import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A908: Changes, Files and Checks as real panels of the dock
// window, and a file that opens as a tab. The window is the fixture's
// (`A905Scene`), never on the screen, driven as a person's mouse would drive
// it (`A905Pointer`); a click on a button of a view is its `performClick`.

/// The review of a scene: its controller, the view of each drawer's tab and
/// the body that it holds.
@MainActor
private struct DockReview {
    let scene: A905Scene
    let review: ReviewController
    let host: DockReviewHost

    init(_ scene: A905Scene) throws {
        self.scene = scene
        review = try #require(scene.controller.review)
        host = try #require(scene.controller.reviewHost)
    }

    func tab(_ kind: DrawerKind) throws -> DockReviewView {
        try #require(scene.dock.panel(DockReviewHost.panelID(kind))?.view as? DockReviewView)
    }

    func body<View: NSView>(_ kind: DrawerKind, as type: View.Type) throws -> View {
        try #require(try tab(kind).body as? View)
    }

    /// The color of the pixel at `point` of `view`, in a PNG of the window.
    func color(in png: Data, of view: NSView, at point: CGPoint) throws -> NSColor {
        try #require(Snapshotter.color(in: png, at: view.convert(point, to: scene.root)))
    }
}

/// The tab of the chat "Tie-break rule" (`DockChatHost.panelID`).
private let tieRule = "chat:\(Fixture.chatIDs[0])"
private let scoreFight = Fixture.reviewFile
private let scoreTest = "web/lib/scoring/score-fight.test.ts"
private let route = "web/app/api/v1/fights/[id]/standings/route.ts"

/// The pictures that the lead looks at, beside the web's.
@MainActor
private func shoot(_ scene: A905Scene, _ name: String) throws {
    try scene.png().write(to: shotsDir.appendingPathComponent(name))
}

@MainActor @Test func a908_changesShowsTheThreeChangedFilesOfTheSampleWithTheirCountsAndItsTabSays3() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = try DockReview(scene)
    let changes = try dock.body(.changes, as: ChangesDrawerView.self)
    #expect(changes.window === scene.window)
    #expect(changes.frame == (try dock.tab(.changes)).bodyRect)
    #expect(changes.model.files.map(\.path) == [route, scoreTest, scoreFight])
    for (path, added, removed) in [(route, 2, 1), (scoreTest, 18, 0), (scoreFight, 12, 3)] as [(String, UInt64, UInt64)] {
        #expect(isShown(changes, ChangesID.file(path)), "\(path)")
        let counts = try #require(find(changes, ChangesID.counts(path)))
        #expect(text(counts, ChangesID.added) == DiffCount.addedText(added))
        #expect(text(counts, ChangesID.removed) == DiffCount.removedText(removed))
    }
    // The diff of the selected file, as design 15's drawer shows it.
    #expect(changes.model.selectedPath == scoreFight)
    #expect(shownText(changes).contains("tiedWith: number;"))
    #expect(scene.dock.panel("changes")?.aside == "3")
    #expect(dock.host.shownDrawers == [.changes])
}

@MainActor @Test func a908_filesBesideTheChatsAndChangesInItsGroupShowTheirRealViewsAtOnce() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = try DockReview(scene)
    let changes = try dock.body(.changes, as: ChangesDrawerView.self)
    #expect((try dock.tab(.files)).window == nil, "Files waits behind Changes")

    let chats = try scene.group(holding: tieRule)
    try A905Pointer(window: scene.window).drag(from: scene.tab("files"), to: CGPoint(x: chats.maxX - 30, y: chats.midY), in: scene.dock)
    scene.root.layoutSubtreeIfNeeded()
    #expect(try scene.group(holding: "files").minX > scene.group(holding: tieRule).maxX)
    #expect(scene.dock.model.group(holding: "changes")?.active == "changes")
    #expect(dock.host.shownDrawers == [.changes, .files])

    let files = try dock.body(.files, as: FilesDrawerView.self)
    #expect(files.window === scene.window)
    #expect(files.frame == (try dock.tab(.files)).bodyRect)
    #expect(try dock.body(.changes, as: ChangesDrawerView.self) === changes, "the same view, never made again")
    #expect(changes.window === scene.window)
    // The sample's tree, its folders open as in design 15, its open file marked.
    let rows = files.model.rows.map(\.id)
    #expect(rows.contains(scoreFight) && rows.contains("web/lib/scoring/civil-day.ts") && rows.contains("AGENTS.md"))
    #expect(files.model.selectedPath == scoreFight)
    #expect(isShown(changes, ChangesID.file(route)))
    try shoot(scene, "a908-files-beside-changes-graphite.png")
}

@MainActor @Test func a908_aClickOnAChangedFileOpensItAsATabWithTheChatsAndClosingTheTabClosesTheEditor() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = try DockReview(scene)
    let pointer = A905Pointer(window: scene.window)
    let changes = try dock.body(.changes, as: ChangesDrawerView.self)
    let file = DockReviewHost.filePanelID(scoreFight)
    let chats = try scene.groupID(holding: tieRule)
    #expect(scene.dock.panel(file) == nil)

    #expect(press(changes, ChangesID.file(scoreFight)))
    scene.root.layoutSubtreeIfNeeded()
    let group = try #require(scene.dock.model.group(holding: file))
    #expect(group.id == chats)
    #expect(group.active == file)
    #expect(group.tabs.last == file)
    let panel = try #require(scene.dock.panel(file))
    #expect(panel.title == "score-fight.ts")
    #expect(panel.glyph == .file)
    #expect(panel.isWork)
    let editor = try #require(panel.view as? EditorView)
    #expect(editor.identifier?.rawValue == ShellID.cover)
    #expect(editor.window === scene.window)
    #expect(shownText(editor).contains("export function competitionRank(value: number, values: number[]): number {"))
    // Changes stays in front of its group, with the file selected.
    #expect(scene.dock.model.group(holding: "changes")?.active == "changes")
    #expect(changes.window === scene.window)
    try shoot(scene, "a908-file-tab-graphite.png")

    // The chat in front again; a second click brings the same tab forward.
    try pointer.click(at: scene.tab(tieRule), in: scene.dock)
    #expect(scene.dock.model.group(chats)?.active == tieRule)
    #expect(editor.window == nil)
    #expect(press(changes, ChangesID.file(scoreFight)))
    scene.root.layoutSubtreeIfNeeded()
    #expect(scene.dock.model.group(chats)?.active == file)
    #expect(scene.dock.panel(file)?.view === editor, "the same editor in the same tab")
    #expect(scene.dock.model.panels.filter { $0.hasPrefix("file:") } == [file])

    // Its close button closes the tab and the editor, as the editor's own close does.
    let close = DockTabArt(tokens: scene.dock.tokens).closeRect(in: try scene.tabRect(file))
    try pointer.click(at: CGPoint(x: close.midX, y: close.midY), in: scene.dock)
    scene.root.layoutSubtreeIfNeeded()
    #expect(!scene.dock.model.panels.contains(file))
    #expect(scene.dock.panel(file) == nil, "a closed file is not listed by \"+\"")
    #expect(editor.window == nil)
    #expect(find(scene.root, ShellID.cover) == nil)
    #expect(scene.dock.model.group(chats)?.active == tieRule)
    #expect(try #require(scene.controller.chat).pane.window === scene.window)
    // The editor is gone: the next open makes a new one.
    #expect(press(changes, ChangesID.file(scoreFight)))
    let again = try #require(scene.dock.panel(file)?.view as? EditorView)
    #expect(again !== editor)
    #expect(again.window === scene.window)
}

@MainActor @Test func a908_aLineOfTheDiffOrAFileOfFilesOpensItsFileAsATabToo() throws {
    let scene = try A905Scene(theme: "cursor")
    defer { scene.finish() }
    let dock = try DockReview(scene)
    let chats = try scene.groupID(holding: tieRule)
    let changes = try dock.body(.changes, as: ChangesDrawerView.self)
    // The first line of the diff of score-fight.ts (row 0 is the head of its hunk).
    changes.activateDiffRow(1)
    scene.root.layoutSubtreeIfNeeded()
    let file = DockReviewHost.filePanelID(scoreFight)
    #expect(scene.dock.model.group(chats)?.active == file)
    #expect(scene.dock.panel(file)?.view is EditorView)

    try A905Pointer(window: scene.window).click(at: scene.tab("files"), in: scene.dock)
    let files = try dock.body(.files, as: FilesDrawerView.self)
    files.activate(row: try #require(files.model.rows.firstIndex { $0.id == route }))
    scene.root.layoutSubtreeIfNeeded()
    // One editor at a time, as in design 15: route.ts takes the place of the tab before.
    let other = DockReviewHost.filePanelID(route)
    #expect(scene.dock.model.group(chats)?.active == other)
    #expect(scene.dock.panel(file) == nil)
    #expect(scene.dock.panel(other)?.title == "route.ts")
    let editor = try #require(scene.dock.panel(other)?.view as? EditorView)
    #expect(editor.window === scene.window)
    // The fixture has no host to read it from: the editor says so, as design 15's does.
    #expect(shownText(editor).contains("no connection to this host"))
    #expect(files.model.selectedPath == route)
    try shoot(scene, "a908-file-tab-cursor.png")

    // The editor's own close button takes its tab away too.
    #expect(press(editor, EditorID.close))
    scene.root.layoutSubtreeIfNeeded()
    #expect(scene.dock.panel(other) == nil)
    #expect(editor.window == nil)
    #expect(scene.dock.model.group(chats)?.active == tieRule)
}

@MainActor @Test func a908_closingTheTabOfAFileWithTextNotSavedAsksFirstAndKeepEditingKeepsTheTab() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = try DockReview(scene)
    let pointer = A905Pointer(window: scene.window)
    let file = DockReviewHost.filePanelID(scoreFight)
    #expect(press(try dock.body(.changes, as: ChangesDrawerView.self), ChangesID.file(scoreFight)))
    let editor = try #require(scene.dock.panel(file)?.view as? EditorView)
    try a35Type(editor, "// a change not saved\n")
    #expect(editor.isDirty)
    var asked: [String] = []
    dock.review.confirmDiscard = { path in
        asked.append(path)
        return false
    }
    func closeTab() throws {
        let close = DockTabArt(tokens: scene.dock.tokens).closeRect(in: try scene.tabRect(file))
        try pointer.click(at: CGPoint(x: close.midX, y: close.midY), in: scene.dock)
        scene.root.layoutSubtreeIfNeeded()
    }

    // "Keep editing": the editor stays, with its text, and its tab comes back in front.
    try closeTab()
    #expect(asked == [scoreFight])
    #expect(scene.dock.model.group(holding: file)?.active == file)
    #expect(scene.dock.panel(file)?.view === editor)
    #expect(editor.window === scene.window)
    #expect(editor.isDirty)

    // "Close without saving": both go.
    dock.review.confirmDiscard = { _ in true }
    try closeTab()
    #expect(scene.dock.panel(file) == nil)
    #expect(editor.window == nil)
    #expect(dock.review.unsavedEditors.isEmpty)
}

@MainActor @Test func a908_checksShowsTheChecksOfTheSampleAndItsTabSays3Of5() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = try DockReview(scene)
    #expect(scene.dock.panel("checks")?.aside == "3/5")
    try A905Pointer(window: scene.window).click(at: scene.tab("checks"), in: scene.dock)
    scene.root.layoutSubtreeIfNeeded()
    let checks = try dock.body(.checks, as: ChecksDrawerView.self)
    #expect(checks.window === scene.window)
    #expect(dock.host.shownDrawers == [.checks])
    let sample: [(String, CheckInfo.State)] = [
        ("Bugbot review", .skipped), ("Database tests", .passed), ("Typecheck", .passed), ("Web tests", .passed), ("iOS simulator build", .pending),
    ]
    #expect(checks.model.checks.map(\.name) == sample.map(\.0))
    for (name, state) in sample {
        #expect(isShown(checks, ChecksID.row(name)), "\(name)")
        #expect(text(checks, ChecksID.word(name)) == state.word)
    }
    try shoot(scene, "a908-checks-graphite.png")
}

@MainActor @Test func a908_afterClayThePixelsOfTheChangesPanelAreClays() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = try DockReview(scene)
    let pointer = A905Pointer(window: scene.window)
    let changes = try dock.body(.changes, as: ChangesDrawerView.self)
    // The ground of the list (left of its rows) and of the diff (left of
    // the numbers of its first line).
    func grounds(_ png: Data) throws -> (list: NSColor, diff: NSColor) {
        let line = try #require(find(changes, ChangesID.diffRow(1)))
        return (try dock.color(in: png, of: changes, at: CGPoint(x: 2, y: 2)), try dock.color(in: png, of: line, at: CGPoint(x: 2, y: line.bounds.midY)))
    }
    let graphite = StyleTokens.of("graphite")
    var (list, diff) = try grounds(try scene.png())
    #expect(close(list, graphite.frame.color()))
    #expect(close(diff, graphite.work.color()))
    // Files made once, then behind its tab while the theme changes.
    try pointer.click(at: scene.tab("files"), in: scene.dock)
    let files = try dock.body(.files, as: FilesDrawerView.self)
    try pointer.click(at: scene.tab("changes"), in: scene.dock)
    #expect(files.window == nil)

    scene.style.select("clay")
    scene.root.layoutSubtreeIfNeeded()
    let clay = StyleTokens.of("clay")
    #expect(!close(clay.frame.color(), graphite.frame.color()))
    let png = try scene.png()
    try png.write(to: shotsDir.appendingPathComponent("a908-after-clay.png"))
    #expect(try dock.body(.changes, as: ChangesDrawerView.self) === changes)
    (list, diff) = try grounds(png)
    #expect(close(list, clay.frame.color()))
    #expect(close(diff, clay.work.color()))

    try pointer.click(at: scene.tab("files"), in: scene.dock)
    scene.root.layoutSubtreeIfNeeded()
    #expect(try dock.body(.files, as: FilesDrawerView.self) === files)
    let box = try #require(find(files, FilesID.filter)?.superview)
    #expect(close(try dock.color(in: try scene.png(), of: box, at: CGPoint(x: 2, y: box.bounds.midY)), clay.raised.color()))
}

@MainActor @Test func a908_withNoWorkspaceEachDrawerInFrontSaysSoInItsOwnTab() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let dock = try DockReview(scene)
    let chats = try scene.group(holding: tieRule)
    try A905Pointer(window: scene.window).drag(from: scene.tab("files"), to: CGPoint(x: chats.maxX - 30, y: chats.midY), in: scene.dock)
    dock.review.selection = { nil }
    dock.review.changed()
    scene.root.layoutSubtreeIfNeeded()

    let inChanges = try dock.body(.changes, as: DrawerHintView.self)
    let inFiles = try dock.body(.files, as: DrawerHintView.self)
    #expect(inChanges !== inFiles)
    for hint in [inChanges, inFiles] {
        #expect(hint.window === scene.window)
        #expect(text(hint, ReviewID.hintText) == "No workspace is open.")
        #expect(text(hint, ReviewID.hintButton) == "Show workspaces")
    }
    // No count with no workspace, and no state of it in the title bar.
    #expect(scene.dock.panel("changes")?.aside == nil)
    #expect(scene.dock.panel("checks")?.aside == nil)
    #expect(find(scene.root, ShellID.headerRight) == nil)
    // The button brings the workspaces back.
    scene.dock.change { $0.close("workspaces") }
    #expect(press(inChanges, ReviewID.hintButton))
    #expect(scene.dock.model.panels.contains("workspaces"))
}

@MainActor @Test func a908_thePullRequestOfTheWorkspaceSitsAtTheRightOfTheTitleBar() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let parts = try #require(find(scene.root, ShellID.headerRight))
    #expect(parts.superview === scene.root)
    #expect(parts.frame.minY >= 0 && parts.frame.maxY <= DockMetrics.titleBar)
    #expect(abs(parts.frame.maxX - (scene.root.bounds.width - DockMetrics.titleTrail)) < 1)
    #expect(isShown(parts, ReviewID.part("pr")))
    #expect(shownText(find(parts, ReviewID.part("pr"))).contains("#412"))
    #expect(isShown(parts, ReviewID.part("counts")))
}

/// FNV-1a, 64 bits: the print of a picture, to compare it with one taken before.
private func print64(_ data: Data) -> UInt64 {
    data.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
}

/// The prints of `PitwallApp --fixture --screenshot <file> --drawer <kind>`,
/// taken before this card changed the review: design 15 draws them still.
private let design15Prints: [DrawerKind: UInt64] = [
    .files: 0x7e09_3769_20d9_0b67,
    .changes: 0x3c8d_7bbe_ee74_ed89,
    .checks: 0x36d1_5ec5_7f39_e84b,
]

@MainActor @Test(arguments: [DrawerKind.files, .changes, .checks])
func a908_design15DrawsEachDrawerAsBefore(_ kind: DrawerKind) throws {
    #expect(Theme.style == nil, "no dock window is alive: design 15's own colors")
    let fixture = try Fixture.chatWindow(drawer: kind)
    let size = Theme.Metric.referenceSize
    // As `PitwallApp --screenshot` draws it: in a window that never shows.
    let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true)
    window.contentView = fixture.shell
    let png = try Snapshotter.png(of: fixture.shell, size: size)
    try png.write(to: shotsDir.appendingPathComponent("a908-design15-\(kind.rawValue).png"))
    #expect(print64(png) == design15Prints[kind], "design 15 with the \(kind.rawValue) drawer is not the picture of before")
}
