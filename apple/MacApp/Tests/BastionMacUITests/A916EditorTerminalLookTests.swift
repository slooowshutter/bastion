import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Tests of card A916: in the dock window, a file's tab, the terminals and
// the right side of the title bar wear the web's look (`Theme.Code`,
// `Theme.Review`, `v11-graphite-dock.tsx`; card A921 folded the tables
// `Code.Web` and `Review.Web` into them); design 15's window went with card
// A920. The window is the
// fixture's (`A905Scene`), never on the screen; a click on a button is its
// `performClick`.

private let scoreFight = Fixture.reviewFile

/// The tab of score-fight.ts in a scene, opened as a person opens it: a
/// click on its row in Changes.
@MainActor
private func openScoreFight(_ scene: A905Scene) throws -> EditorView {
    let changes = try #require((scene.dock.panel(DockReviewHost.panelID(.changes))?.view as? DockReviewView)?.body as? ChangesDrawerView)
    #expect(press(changes, ChangesID.file(scoreFight)))
    scene.root.layoutSubtreeIfNeeded()
    return try #require(scene.dock.panel(DockReviewHost.filePanelID(scoreFight))?.view as? EditorView)
}

/// The color of the pixel at `point` of `view`, in a PNG of the scene's window.
@MainActor
private func color(_ scene: A905Scene, in png: Data, of view: NSView, at point: CGPoint) throws -> NSColor {
    try #require(Snapshotter.color(in: png, at: view.convert(point, to: scene.root)))
}

/// The color of the first character of a label.
@MainActor
private func colorOf(_ text: String, in field: NSTextField) -> NSColor? {
    let string = field.attributedStringValue
    let range = (string.string as NSString).range(of: text)
    guard range.location != NSNotFound else { return nil }
    return string.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? NSColor
}

@MainActor @Test(arguments: ["graphite", "cursor", "clay"])
func a916_aFileTabShowsThePathLineAndTheCodeAtTheWebsSize(_ theme: String) throws {
    let scene = try A905Scene(theme: theme)
    defer { scene.finish() }
    let look = Theme.Code.self
    let tokens = StyleTokens.of(theme)
    let editor = try openScoreFight(scene)
    #expect(editor.window === scene.window)

    // The path line: the path itself, in the interface's face at 12.5; the
    // folders in the web's `mute`, a "/" in its `faint`, the name in `text`.
    let path = try #require(find(editor, EditorID.path) as? NSTextField)
    #expect(path.stringValue == scoreFight)
    let pathFont = try #require(path.attributedStringValue.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
    #expect(pathFont.pointSize == look.pathSize && !pathFont.isFixedPitch)
    #expect(close(colorOf("web", in: path), Theme.List.mute))
    #expect(close(colorOf("/", in: path), Theme.List.faint))
    #expect(close(colorOf("score-fight.ts", in: path), Theme.Color.text))
    let pathFrame = topFrame(path, in: editor)
    #expect(pathFrame.minX == look.headPaddingX && pathFrame.maxY <= look.headHeight)
    // Nothing to save: no "Save"; the close button stays, as the web's icon button.
    #expect(!isShown(editor, EditorID.save) && isShown(editor, EditorID.close))
    #expect(topFrame(try #require(find(editor, EditorID.close)), in: editor).size == CGSize(width: look.button, height: look.button))

    // The code: the system's monospaced face at 12.5 on lines of 20, the
    // numbers in a column of 58, under the path line.
    let text = try #require(find(editor, CodeViewID.text) as? NSTextView)
    let storage = try #require(text.textStorage)
    let font = try #require(storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
    #expect(font.pointSize == look.size && font.isFixedPitch)
    let paragraph = try #require(storage.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
    #expect(paragraph.minimumLineHeight == look.lineHeight && paragraph.maximumLineHeight == look.lineHeight)
    #expect(find(editor, CodeViewID.gutter)?.frame.width == look.gutterWidth)
    let code = try #require(find(editor, EditorID.code))
    #expect(topFrame(code, in: editor).minY == look.headHeight)
    #expect(topFrame(code, in: editor).maxY == editor.bounds.height - look.footHeight)
    #expect(shownText(editor).contains("export function competitionRank(value: number, values: number[]): number {"))

    // The foot, quiet: 12 in the web's `mute`.
    let language = try #require(find(editor, EditorID.language) as? NSTextField)
    #expect(language.stringValue == "TypeScript" && language.font?.pointSize == look.footSize && close(language.textColor, Theme.List.mute))
    #expect(topFrame(language, in: editor).minX == look.headPaddingX)

    // On the theme's work: under the path line, and right of a short line of code.
    let png = try scene.png()
    #expect(close(try color(scene, in: png, of: editor, at: CGPoint(x: editor.bounds.midX, y: editor.bounds.height - 4)), tokens.work.color()))
    let ground = try color(scene, in: png, of: code, at: CGPoint(x: code.bounds.maxX - 40, y: code.bounds.height - look.paddingTop - look.lineHeight * 1.5))
    #expect(close(ground, tokens.work.color()))
    try png.write(to: shotsDir.appendingPathComponent("a916-file-\(theme).png"))
}

@MainActor @Test func a916_afterClayTheEditorIsOnClaysWorkAndSaveShowsOnlyWithSomethingToSave() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let look = Theme.Code.self
    let editor = try openScoreFight(scene)
    let code = try #require(find(editor, EditorID.code))
    let point = CGPoint(x: editor.bounds.midX, y: editor.bounds.height - 4)
    #expect(close(try color(scene, in: try scene.png(), of: editor, at: point), StyleTokens.of("graphite").work.color()))

    scene.style.select("clay")
    scene.root.layoutSubtreeIfNeeded()
    let clay = StyleTokens.of("clay")
    #expect(!close(clay.work.color(), StyleTokens.of("graphite").work.color()))
    let png = try scene.png()
    try png.write(to: shotsDir.appendingPathComponent("a916-file-after-clay.png"))
    #expect(scene.dock.panel(DockReviewHost.filePanelID(scoreFight))?.view === editor, "the same editor, not made again")
    #expect(close(try color(scene, in: png, of: editor, at: point), clay.work.color()))
    #expect(close(try color(scene, in: png, of: code, at: CGPoint(x: code.bounds.maxX - 40, y: code.bounds.height - look.paddingTop - look.lineHeight * 1.5)), clay.work.color()))
    // The path's folders in Clay's `mute`.
    let path = try #require(find(editor, EditorID.path) as? NSTextField)
    #expect(close(colorOf("web", in: path), Theme.List.mute) && close(Theme.List.mute, RGB.mix(clay.soft, clay.window, 0.83).color()))

    // A change of the text: "Save" shows, the web's main button, and sends the text.
    try a35Type(editor, "// a change not saved\n")
    editor.layoutSubtreeIfNeeded()
    #expect(editor.isDirty && isShown(editor, EditorID.save))
    let save = try #require(find(editor, EditorID.save) as? NSButton)
    #expect(save.title == "Save" && save.isEnabled)
    #expect(topFrame(save, in: editor).height == look.saveHeight)
    #expect(topFrame(save, in: editor).maxX == topFrame(try #require(find(editor, EditorID.close)), in: editor).minX - look.saveGap)
    try scene.png().write(to: shotsDir.appendingPathComponent("a916-file-edited-clay.png"))
    var seen: [EditorAction] = []
    editor.onAction = { seen.append($0) }
    #expect(press(editor, EditorID.save))
    #expect(seen == [.save("// a change not saved\n")])
}

@MainActor @Test func a916_aTerminalTabsSurfaceHasTheWebsPaddingAndRows() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let look = Theme.Code.self
    let tab = try #require(scene.dock.panel("term:t-tests")?.view as? DockTerminalView)
    let surface = tab.surface
    #expect(surface.window === scene.window)
    // The web's `px-5 pb-4` and no room above the text (card A921: the
    // sides take the web's 20, they kept design 15's 16).
    #expect(Theme.Metric.terminalPaddingTop == 0 && Theme.Metric.terminalPaddingX == 20)
    #expect(surface.frame == CGRect(x: 20, y: 0, width: tab.bounds.width - 40, height: tab.bounds.height - 16))
    // Rows of 20: as many as fit, the sample's last line on the last.
    #expect(surface.rows == Int(surface.frame.height / look.terminalLineHeight))
    #expect(trimmed(surface.screenLines()).last == "standings-tie-break git:(bern/standings-tie-break)")
    try scene.png().write(to: shotsDir.appendingPathComponent("a916-dock-graphite.png"))
}

/// How far the pixels of the band `rows` (in points from the top) of a
/// picture at 2 pixels a point, over its first `width` points, stand from
/// its ground (the pixel at the top left), on average, from 0 to 1.
private func ink(_ png: Data, rows: Range<CGFloat>, width: CGFloat) throws -> Double {
    let bitmap = try #require(NSBitmapImageRep(data: png))
    func level(_ x: Int, _ y: Int) -> CGFloat {
        guard let color = bitmap.colorAt(x: x, y: y) else { return 0 }
        return max(color.redComponent, color.greenComponent, color.blueComponent)
    }
    let ground = level(0, 0)
    var sum: CGFloat = 0
    var count = 0
    for y in Int(rows.lowerBound * 2)..<Int(rows.upperBound * 2) {
        for x in 0..<Int(width * 2) {
            sum += abs(level(x, y) - ground)
            count += 1
        }
    }
    return Double(sum) / Double(max(1, count))
}

@MainActor @Test func a916_theTopOfATerminalDissolvesOnlyWhileLinesAreAboveTheScreen() throws {
    let look = Theme.Code.self
    let ground = NSColor(srgbHex: 0x1a1a19)
    func picture(lines: Int) throws -> (png: Data, surface: SwiftTermSurface) {
        let size = NSSize(width: 360, height: 6 * look.terminalLineHeight + 10)
        let surface = SwiftTermSurface(frame: NSRect(origin: .zero, size: size))
        surface.setLook(font: Theme.Font.mono(look.terminalSize), lineHeight: look.terminalLineHeight, fade: look.terminalFade)
        surface.setColors(background: ground, text: .white, cursor: .white)
        let window = host(surface, size: size)
        surface.fit()
        surface.feed(Data(Array(repeating: "Tie-break rule holds", count: lines).joined(separator: "\r\n").utf8))
        let png = try Snapshotter.png(of: surface, size: size)
        _ = window
        return (png, surface)
    }
    // The rows at the bottom, the 10 points left over above them. The upper
    // part of the letters of the first row and of the second.
    let top: CGFloat = 10
    let first = (top + 4)..<(top + 11)
    let second = (top + look.terminalLineHeight + 4)..<(top + look.terminalLineHeight + 11)

    let short = try picture(lines: 3)
    #expect(short.surface.rows == 6)
    #expect(trimmed(short.surface.screenLines()).first == "Tie-break rule holds")
    let plainFirst = try ink(short.png, rows: first, width: 150)
    let plainSecond = try ink(short.png, rows: second, width: 150)
    #expect(plainSecond > 0.02, "the second row has text")
    #expect(abs(plainFirst - plainSecond) < plainSecond * 0.05, "nothing above the screen: the first row is whole (\(plainFirst), \(plainSecond))")

    let long = try picture(lines: 30)
    #expect(long.surface.scrollbackLineCount > 0)
    let fadedFirst = try ink(long.png, rows: first, width: 150)
    let fadedSecond = try ink(long.png, rows: second, width: 150)
    #expect(fadedSecond > 0.02)
    #expect(abs(fadedSecond - plainSecond) < plainSecond * 0.05, "the second row is whole")
    #expect(fadedFirst < fadedSecond * 0.7, "lines above the screen: the first row dissolves (\(fadedFirst), \(fadedSecond))")
    try long.png.write(to: shotsDir.appendingPathComponent("a916-terminal-fade.png"))
}

@MainActor @Test func a916_theTitleBarShowsTheSamplesPRAsAQuietChipAndCreatePRWithoutOne() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let look = Theme.Review.self
    let graphite = StyleTokens.of("graphite")
    let review = try #require(scene.controller.review)
    let parts = try #require(find(scene.root, ReviewID.header))
    let bar = try #require(find(parts, ReviewID.part("pr")) as? PullRequestBarView)
    var seen: [PullRequestBarAction] = []
    // Recorded only: the real action would open a browser or send a prompt.
    bar.onAction = { seen.append($0) }

    // The sample's pull request: "PR #412" in `soft`, quiet, 28 high, its
    // tooltip and its click as before. Card A28c: its three files that are
    // not committed make the action button "Commit and push", beside it.
    let chip = try #require(find(bar, PullRequestBarID.chip) as? NSButton)
    #expect(isShown(bar, PullRequestBarID.chip) && text(bar, PullRequestBarID.action) == "Commit and push")
    #expect(chip.attributedTitle.string == "PR #412")
    #expect(close(chip.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, Theme.Color.soft))
    #expect(chip.toolTip == "Pull request #412, open")
    let chipFrame = topFrame(chip, in: scene.root)
    #expect(chipFrame.height == look.barHeight && abs(chipFrame.midY - DockMetrics.titleBar / 2) <= 0.5)
    var png = try scene.png()
    try png.write(to: shotsDir.appendingPathComponent("a916-title-pr-graphite.png"))
    #expect(close(try color(scene, in: png, of: chip, at: CGPoint(x: 2, y: chip.bounds.midY)), graphite.window.color()), "nothing behind")
    // The diff's counts still follow it.
    #expect(isShown(parts, ReviewID.part("counts")))
    #expect(press(bar, PullRequestBarID.chip))
    #expect(seen == [.openURL("https://github.com/fitfight/fitfight/pull/412")])

    // The branch loses its pull request, its files committed and pushed:
    // the web's "Create PR" on `raised` (card A28c's action button).
    var git = try #require(review.git)
    git.clearPullRequest()
    git.uncommitted = 0
    git.unpushed = 0
    review.receive(.state(workspaceID: Fixture.chatWorkspaceID, git), from: Fixture.workHostID)
    scene.root.layoutSubtreeIfNeeded()
    #expect(!isShown(bar, PullRequestBarID.chip) && isShown(bar, PullRequestBarID.action))
    let create = try #require(find(bar, PullRequestBarID.action) as? NSButton)
    #expect(create.attributedTitle.string == "Create PR")
    #expect(topFrame(create, in: scene.root).height == look.barHeight)
    png = try scene.png()
    try png.write(to: shotsDir.appendingPathComponent("a916-title-create-graphite.png"))
    #expect(close(try color(scene, in: png, of: create, at: CGPoint(x: 2, y: create.bounds.midY)), graphite.raised.color()))
    #expect(press(bar, PullRequestBarID.action))
    #expect(seen.last == .run(.createPullRequest))

    // The host chip, quiet, beside it; and both take Clay's colors.
    scene.controller.root.setHost(HostChip(id: "home", name: "Home Mac", shortName: "Home", colorHex: "#4ade80"))
    scene.style.select("clay")
    scene.root.layoutSubtreeIfNeeded()
    let chipView = scene.controller.root.hostChip
    #expect(!chipView.isHidden && chipView.frame.height == DockMetrics.headerButton)
    #expect(chipView.frame.maxX + DockMetrics.hostGap == parts.frame.minX)
    png = try scene.png()
    try png.write(to: shotsDir.appendingPathComponent("a916-title-create-host-clay.png"))
    #expect(close(try color(scene, in: png, of: create, at: CGPoint(x: 2, y: create.bounds.midY)), StyleTokens.of("clay").raised.color()))
}
