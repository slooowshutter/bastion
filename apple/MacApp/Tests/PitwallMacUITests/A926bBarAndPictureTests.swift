import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A926b: the bar of a workspace that is not ready, and of one
// that moves, in the dock's look, at the foot of the tab Workspaces of the
// dock window (never on the screen), in three themes; and a picture of the
// dock window with a sheet over its terminal, with no stray line of the
// terminal's text. Pictures in /tmp/a926b-shots/. The dock window sets
// `Theme.style`: each scene puts the default back (`finish`) with no wait
// in between (tasks/A921.md).

private let a926bShots = URL(fileURLWithPath: "/tmp/a926b-shots")
private let a926bMoving = "w-moving"

/// The tab Workspaces of the fixture's dock window in `theme`, at the width
/// of the app's, with design 15's sample of part 2 added to its workspaces
/// ("osaka" failed, "lisbon" sets up) and a workspace that moves to This
/// Mac, whose bar is part 8's (`work.moveBar`).
@MainActor
private final class A926bTab {
    let scene: A905Scene
    let work: WorkController
    let shell: DockWorkShell
    let tokens: StyleTokens
    /// The buttons that the bar of the move sent.
    var moveActions: [MoveBarButton] = []
    /// The bar of the move runs here (its bytes), or waits for "Go on".
    var running = true

    init(theme: String) throws {
        scene = try A905Scene(theme: theme)
        work = try #require(scene.controller.work)
        shell = try #require(scene.controller.workShell)
        tokens = StyleTokens.of(theme)
        var moving = PWWorkspace()
        moving.workspaceID = a926bMoving
        moving.projectID = "p-fitfight"
        moving.name = "tokyo"
        moving.branch = "marc/tokyo"
        moving.state = .moving
        moving.step = .moveOut
        moving.createdMs = 1
        let added = Fixture.workState().workspaces.filter { $0.workspaceID == "w-osaka" || $0.workspaceID == "w-lisbon" } + [moving]
        let hosts = work.hosts()
        work.hosts = {
            hosts.map { host in
                guard host.chip.id == Fixture.workHostID else { return host }
                var state = host.work
                state.workspaces += added
                return WorkHost(chip: host.chip, work: state)
            }
        }
        work.moveBar = { [weak self] selection in
            guard let self else { return nil }
            let progress = MoveProgress(moveID: "m", phase: .carrying, sent: 24_000_000, total: 60_000_000)
            return MoveBarModel.make(selection.workspace, running: self.running ? progress : nil, targetName: "This Mac", bothConnected: true)
        }
        work.moveBarAction = { [weak self] button, _ in self?.moveActions.append(button) }
    }

    /// Selects a workspace: its bar shows at the foot of the tab.
    func show(_ workspaceID: String) {
        work.show(workspaceID: workspaceID, onHost: Fixture.workHostID)
        scene.root.layoutSubtreeIfNeeded()
    }

    var bar: NSView? { shell.view.bar }

    /// The window drawn, kept as `<theme>-<name>.png`.
    func picture(_ name: String, theme: String) throws -> Data {
        let png = try scene.png()
        try FileManager.default.createDirectory(at: a926bShots, withIntermediateDirectories: true)
        try png.write(to: a926bShots.appendingPathComponent("\(theme)-\(name).png"))
        return png
    }

    /// The color of the pixel at `point` of `view` in `png`.
    func color(in png: Data, of view: NSView, at point: CGPoint) throws -> NSColor {
        try #require(Snapshotter.color(in: png, at: view.convert(point, to: scene.root)))
    }
}

@MainActor @Test func a926b_theBarsOfAMovingAndASettingUpWorkspaceInThreeThemes() async throws {
    for theme in ["graphite", "cursor", "clay"] {
        await Task.yield()
        let tab = try A926bTab(theme: theme)
        defer { tab.scene.finish() }
        let tokens = tab.tokens
        // The quiet card of the tab (A914): `tint` over the list's `frame`.
        let cardRGB = RGB.mix(tokens.text, tokens.frame, tokens.tintAlpha)
        let card = cardRGB.color()

        // Setting up: the turning arc in the rows' slot, the step in `soft`, no button.
        tab.show("w-lisbon")
        let setup = try #require(tab.bar as? WorkspaceBarView)
        #expect(text(setup, WorkspaceBarID.text) == "Setting up: Copying files")
        #expect(find(setup, WorkspaceBarID.retry) == nil && find(setup, WorkspaceBarID.discard) == nil)
        let setupText = try #require(find(setup, WorkspaceBarID.text) as? NSTextField)
        #expect(close(setupText.textColor, tokens.soft.color()), "\(theme): the step in the theme's soft")
        let arc = try #require(setup.subviews.first { $0.accessibilityLabel() == AgentDot.working.label })
        #expect((arc.layer?.sublayers?.count ?? 0) == 2, "the web's arc: its ring and its head")
        // The mark and the text start where the rows' marks and names start.
        let row = try #require(find(tab.scene.root, WorkID.row(Fixture.chatWorkspaceID)))
        let rowName = try #require(find(tab.scene.root, WorkID.rowName(Fixture.chatWorkspaceID)))
        #expect(abs(topFrame(setupText, in: tab.scene.root).minX - topFrame(rowName, in: tab.scene.root).minX) < 1)
        #expect(topFrame(arc, in: tab.scene.root).midX - topFrame(row, in: tab.scene.root).minX == Theme.List.rowPaddingX + Theme.List.markSlot / 2)
        let setupPicture = try tab.picture("bar-setting-up", theme: theme)
        #expect(close(try tab.color(in: setupPicture, of: setup, at: CGPoint(x: 10, y: setup.bounds.midY)), card), "\(theme): on the quiet card")

        // Failed: the red dot, the text in `text`, "Try again" and "Discard" as the rows' quiet buttons.
        tab.show("w-osaka")
        let failed = try #require(tab.bar as? WorkspaceBarView)
        #expect(text(failed, WorkspaceBarID.text) == "Failed at linking shared folders: git tracks data/cache")
        #expect(close((find(failed, WorkspaceBarID.text) as? NSTextField)?.textColor, tokens.text.color()))
        #expect(text(failed, WorkspaceBarID.retry) == "Try again" && text(failed, WorkspaceBarID.discard) == "Discard")
        let retry = try #require(find(failed, WorkspaceBarID.retry))
        let discard = try #require(find(failed, WorkspaceBarID.discard))
        #expect(retry.frame.maxX <= discard.frame.minX && discard.frame.maxX <= failed.bounds.width - Theme.List.inset)
        #expect(retry.frame.height == Theme.List.buttonHeight)
        let failedPicture = try tab.picture("bar-failed", theme: theme)
        let dot = try #require(failed.subviews.first { $0.accessibilityLabel() == AgentDot.error.label })
        #expect(close(try tab.color(in: failedPicture, of: dot, at: CGPoint(x: dot.bounds.midX, y: dot.bounds.midY)), Theme.Color.del))
        // A button sits on the card's `tint`, its word in `soft`.
        #expect(close(try tab.color(in: failedPicture, of: retry, at: CGPoint(x: 2, y: retry.bounds.midY)), RGB.mix(tokens.text, cardRGB, tokens.tintAlpha).color()))
        // "Discard" asks first, over the window, as before.
        #expect(press(failed, WorkspaceBarID.discard))
        tab.scene.root.layoutSubtreeIfNeeded()
        #expect(text(tab.scene.root, WorkShellID.discardText) == "Discard this workspace? Files that were made in it are removed.")
        #expect(press(tab.scene.root, WorkShellID.discardCancel))

        // Moving here: the arc, the text, the web's bar of the bytes.
        tab.show(a926bMoving)
        let moving = try #require(tab.bar as? MoveBarView)
        #expect(text(moving, MoveBarID.text) == "Moving to This Mac…")
        let bytes = try #require(find(moving, MoveBarID.bar))
        #expect(bytes.accessibilityValue() as? String == "40 percent" && bytes.frame.height == Theme.Dialog.barHeight)
        #expect(bytes.frame.minX >= (try #require(find(moving, MoveBarID.text))).frame.maxX, "the bar after the text")
        #expect(moving.subviews.contains { $0.accessibilityLabel() == AgentDot.working.label })
        let movingPicture = try tab.picture("bar-moving", theme: theme)
        let blue = try tab.color(in: movingPicture, of: bytes, at: CGPoint(x: 1, y: bytes.bounds.midY))
        #expect(close(blue, Theme.Dialog.blue.color(), tolerance: 6), "\(theme): the web's blue")

        // Moving elsewhere: "Go on" and "Cancel the move", which send their buttons.
        tab.running = false
        tab.show(Fixture.chatWorkspaceID)
        tab.show(a926bMoving)
        let waiting = try #require(tab.bar as? MoveBarView)
        #expect(text(waiting, MoveBarID.text) == "Moving" && find(waiting, MoveBarID.bar) == nil)
        // In the app's narrow tab the short text takes the mark's room, and shows whole.
        #expect(!isCut(waiting, MoveBarID.text), "\(theme): \"Moving\" is whole beside its two buttons")
        #expect(press(waiting, MoveBarID.goOn) && press(waiting, MoveBarID.cancelMove))
        #expect(tab.moveActions == [.goOn, .cancelMove])
        _ = try tab.picture("bar-moving-elsewhere", theme: theme)
    }
}

/// The share of `png`'s pixels under the scrim of a sheet (all but the
/// dialog and its shadow) that are not the same pixels of `under` seen
/// through the scrim, and where the first of them is.
@MainActor
private func a926bStrays(_ png: Data, under: Data, outside dialog: NSRect, scale: CGFloat = 2) -> (count: Int, first: NSPoint?) {
    guard let over = NSBitmapImageRep(data: png), let base = NSBitmapImageRep(data: under) else { return (Int.max, nil) }
    // The scrim of the dock's sheets: black at 60 percent (`SheetOverlay`).
    let through = 0.4
    // The dialog's shadow reaches this far around it.
    let shadow = dialog.insetBy(dx: -140, dy: -140)
    var strays = 0
    var first: NSPoint?
    for y in stride(from: 0, to: over.pixelsHigh, by: 2) {
        for x in stride(from: 0, to: over.pixelsWide, by: 2) {
            let point = NSPoint(x: CGFloat(x) / scale, y: CGFloat(y) / scale)
            guard !shadow.contains(point) else { continue }
            var a = [Int](repeating: 0, count: over.samplesPerPixel)
            var b = [Int](repeating: 0, count: base.samplesPerPixel)
            over.getPixel(&a, atX: x, y: y)
            base.getPixel(&b, atX: x, y: y)
            let far = (0..<3).contains { abs(Double(a[$0]) - Double(b[$0]) * through) > 6 }
            if far {
                strays += 1
                if first == nil { first = point }
            }
        }
    }
    return (strays, first)
}

@MainActor @Test func a926b_aPictureWithASheetOverTheTerminalHasNoStrayLineOfItsText() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    @MainActor func surfaces(_ view: NSView) -> [SwiftTermSurface] {
        ((view as? SwiftTermSurface).map { [$0] } ?? []) + view.subviews.flatMap(surfaces)
    }
    let surface = try #require(surfaces(scene.root).first { !$0.isHiddenOrHasHiddenAncestor })
    let under = try scene.png()
    #expect(!trimmed(surface.screenLines()).isEmpty, "the terminal has its sample text")

    // The move sheet over the window, as the app shows it.
    scene.controller.showMoveSample("ready")
    scene.root.layoutSubtreeIfNeeded()
    let overlay = try #require(scene.root.subviews.last as? SheetOverlay)
    let png = try scene.png()
    try FileManager.default.createDirectory(at: a926bShots, withIntermediateDirectories: true)
    try png.write(to: a926bShots.appendingPathComponent("graphite-sheet-over-the-terminal.png"))
    let dialog = topFrame(overlay.content, in: scene.root)
    let terminal = topFrame(surface, in: scene.root)
    #expect(!dialog.insetBy(dx: -140, dy: -140).contains(terminal), "the terminal is under the scrim, away from the dialog")

    // Every pixel under the scrim is the window's own, seen through the scrim: no stray text, in the terminal or anywhere.
    let strays = a926bStrays(png, under: under, outside: dialog)
    #expect(strays.count == 0, "\(strays.count) stray pixels, the first at \(String(describing: strays.first))")
    // The check sees what a sheet changes: the dialog and its shadow are not the window under them.
    #expect(a926bStrays(png, under: under, outside: .zero).count > 0)
}
