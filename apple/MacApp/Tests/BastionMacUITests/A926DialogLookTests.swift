import AppKit
import Foundation
import BastionKit
import Testing

@testable import BastionMacUI

// Card A926, the builder's tests: part 8's sheets drawn in the dock window
// as the web's dialogs, in three themes, at 1512 by 945: a picture of each
// in /tmp/a926-shots/tests/, and their texts and order as part 8's tests
// assert them. The fixture's dock window sets `Theme.style`; each picture
// puts the default back once it is made, with no wait in between
// (tasks/A921.md). Between two pictures the tests let the main actor go, so
// the waits of the other tests of the suite get their turn.

private let a926Shots = URL(fileURLWithPath: "/tmp/a926-shots/tests")
private let a926Themes = ["graphite", "cursor", "clay"]

/// The fixture's dock window in `theme`, with `show` done to it, drawn at
/// the reference size into `<theme>-<name>.png`; `check` looks at it. The
/// default theme is back when this returns.
@MainActor
private func a926Picture(
    _ name: String, theme: String, show: (DockWindowController) -> Void, check: (NSView, NSView) throws -> Void
) throws {
    let suite = "bastion.test.a926.look.\(theme)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defaults.removePersistentDomain(forName: suite)
    defer {
        Theme.style = Theme.defaultStyle
        defaults.removePersistentDomain(forName: suite)
    }
    let style = StyleModel(defaults: defaults)
    style.select(theme)
    let window = try Fixture.dockWindow(style: style)
    show(window)
    let content = try #require(window.window?.contentView)
    let png = try Snapshotter.png(of: content, size: Theme.Metric.referenceSize)
    try FileManager.default.createDirectory(at: a926Shots, withIntermediateDirectories: true)
    try png.write(to: a926Shots.appendingPathComponent("\(theme)-\(name).png"))
    let overlay = try #require(content.subviews.last as? SheetOverlay, "\(name): a sheet is over the window")
    try check(overlay, overlay.content)
    // The dialog sits on the theme's `--theme-sheet`, inside the window, under the scrim of the other sheets.
    let frame = overlay.content.frame
    #expect(content.bounds.contains(frame), "\(name): the dialog is inside the window")
    let ground = Snapshotter.color(in: png, at: NSPoint(x: frame.minX + 6, y: frame.maxY - 6))
    #expect(close(ground, style.tokens.sheet.color()), "\(name) in \(theme): the ground is the theme's sheet, not \(String(describing: ground))")
    #expect(cutLabels(overlay.content).isEmpty, "\(name): \(cutLabels(overlay.content))")
    withExtendedLifetime(window) {}
}

/// The top of the view with this identifier in `root`, from its top.
@MainActor
private func a926Top(_ root: NSView, _ id: String) throws -> CGFloat {
    topFrame(try #require(find(root, id), "no \(id)"), in: root).minY
}

@MainActor @Test func a926_theMoveSheetInTheDockWindowInThreeThemes() async throws {
    for theme in a926Themes {
        await Task.yield()
        try a926Picture("move-sheet", theme: theme, show: { $0.showMoveSample("ready") }) { _, sheet in
            #expect(text(sheet, MoveSheetID.heading) == "Move Standings tie-break to This Mac?")
            #expect(text(sheet, MoveSheetID.travel) == "The work, the chats, .context/ and the kept files travel: 48.4 MB.")
            #expect(text(sheet, MoveSheetID.stops) == "Chat Review before merge: stopped now\nTerminal tests: closed")
            #expect(isOn(sheet, MoveSheetID.move) && text(sheet, MoveSheetID.cancel) == "Cancel" && !isShown(sheet, MoveSheetID.hide))
            #expect((find(sheet, MoveSheetID.shared("data/fixtures")) as? NSButton)?.state == .on)
            #expect(!isOn(sheet, MoveSheetID.shared("assets/video")), "a folder too large has no switch to turn on")
            // Part 8's order, top to bottom; the main button at the right of "Cancel".
            let order = [
                MoveSheetID.heading, MoveSheetID.travel, MoveSheetID.shared("data/fixtures"), MoveSheetID.shared("assets/video"), MoveSheetID.keptShared,
                MoveSheetID.staysTitle, MoveSheetID.stops, MoveSheetID.newSession, MoveSheetID.move,
            ]
            let tops = try order.map { try a926Top(sheet, $0) }
            #expect(tops == tops.sorted(), "\(theme): \(tops)")
            let move = topFrame(try #require(find(sheet, MoveSheetID.move)), in: sheet)
            let cancel = topFrame(try #require(find(sheet, MoveSheetID.cancel)), in: sheet)
            #expect(move.maxX == sheet.bounds.width - Theme.Dialog.inset && cancel.maxX < move.minX)
        }
    }
    // While it moves, in the default theme: the web's bar of the bytes, "Hide" and "Cancel the move".
    await Task.yield()
    try a926Picture("move-moving", theme: a926Themes[0], show: { $0.showMoveSample("moving") }) { _, sheet in
        #expect(text(sheet, MoveSheetID.heading) == "Moving Standings tie-break to This Mac")
        #expect(find(sheet, MoveSheetID.bar)?.accessibilityValue() as? String == "60 percent")
        #expect(text(sheet, MoveSheetID.cancel) == "Cancel the move" && !isOn(sheet, MoveSheetID.move) && isOn(sheet, MoveSheetID.hide))
    }
}

@MainActor @Test func a926_addAMachineInTheDockWindowInThreeThemesPassingAndFailing() async throws {
    for theme in a926Themes {
        await Task.yield()
        try a926Picture("add-machine-ready", theme: theme, show: { $0.showAddMachineSample("ready") }) { _, sheet in
            #expect(text(sheet, AddMachineID.heading) == "Add a machine" && text(sheet, AddMachineID.intro) == AddMachineSheet.intro)
            #expect(isOn(sheet, AddMachineID.install) && isOn(sheet, AddMachineID.check) && !isShown(sheet, AddMachineID.summary))
            #expect(find(sheet, AddMachineID.found)?.accessibilityLabel() == "build-box, linux arm64, 100.64.0.7")
            let install = topFrame(try #require(find(sheet, AddMachineID.install)), in: sheet)
            let close = topFrame(try #require(find(sheet, AddMachineID.close)), in: sheet)
            #expect(install.maxX == sheet.bounds.width - Theme.Dialog.inset && close.maxX < install.minX)
        }
        await Task.yield()
        try a926Picture("add-machine-failing", theme: theme, show: { $0.showAddMachineSample("failing") }) { _, sheet in
            #expect(text(sheet, AddMachineID.summary) == "3 checks need you: root, linger, gh" && isShown(sheet, AddMachineID.summary))
            #expect(!isOn(sheet, AddMachineID.install))
            // A failing check's command sits in the approval card's box, with its "Copy"; a passing one has none.
            #expect(text(sheet, AddMachineID.command("linger")) == "sudo loginctl enable-linger $USER")
            #expect(text(sheet, AddMachineID.copy("linger")) == "Copy" && find(sheet, AddMachineID.copy("ssh")) == nil)
            let box = try #require(find(sheet, AddMachineID.command("linger"))?.superview)
            #expect(box.layer?.backgroundColor == Theme.Chat.approvalBoxFill.cgColor)
            #expect(find(sheet, AddMachineID.row("codex"))?.subviews.compactMap { $0 as? NSImageView }.first?.accessibilityLabel() == "codex: Optional, not found")
            // The checks in the order of the tool, under the field.
            let names = ["ssh", "system", "tailscale", "tailnet", "root", "disk", "systemd", "linger", "git", "gh", "claude", "codex"]
            let tops = try [a926Top(sheet, AddMachineID.name)] + names.map { try a926Top(sheet, AddMachineID.row($0)) }
            #expect(tops == tops.sorted(), "\(theme): \(tops)")
        }
    }
}

@MainActor @Test func a926_theOldCopySheetAndTheMovedRowsInThreeThemes() async throws {
    for theme in a926Themes {
        await Task.yield()
        try a926Picture("old-copy", theme: theme, show: { $0.showMovedRowsSample("old-copy") }) { overlay, sheet in
            #expect(text(sheet, OldCopyID.heading) == "Remove the old copy of Strava TOS workaround?")
            #expect(!isOn(sheet, OldCopyID.remove) && isOn(sheet, OldCopyID.cancel) && !isShown(sheet, OldCopyID.nameAgain))
            // The list under the scrim has the moving and the moved rows.
            let window = try #require(overlay.superview)
            #expect(text(window, WorkID.rowDetail(DockPartEightSample.movingID)) == "Moving")
            #expect(text(window, WorkID.rowDetail(DockPartEightSample.movedID)) == "On This Mac")
        }
    }
    // The second question of a changed copy, in the default theme.
    await Task.yield()
    try a926Picture("old-copy-changed", theme: a926Themes[0], show: { $0.showMovedRowsSample("old-copy-changed") }) { _, sheet in
        #expect(text(sheet, OldCopyID.second)?.hasPrefix("3 files of the old copy changed") == true)
        #expect(isShown(sheet, OldCopyID.nameAgain) && isOn(sheet, OldCopyID.remove), "the name typed twice")
        let order = [OldCopyID.heading, OldCopyID.text, OldCopyID.name, OldCopyID.second, OldCopyID.nameAgain, OldCopyID.remove]
        let tops = try order.map { try a926Top(sheet, $0) }
        #expect(tops == tops.sorted(), "\(tops)")
    }
}

@MainActor @Test func a926_theDialogGrowsWithWhatItShowsAndKeepsItsTop() throws {
    let model = DockPartEightSample.addMachine("start")
    let sheet = AddMachineSheet(model: model)
    let overlay = SheetOverlay(dialog: sheet, size: AddMachineSheet.size)
    let window = host(overlay, size: Theme.Metric.referenceSize)
    defer { window.close() }
    let start = sheet.frame
    sheet.model = DockPartEightSample.addMachine("failing")
    overlay.layoutSubtreeIfNeeded()
    #expect(start.height < sheet.frame.height && sheet.frame.minY == start.minY, "it grows down: \(start) to \(sheet.frame)")
    #expect(sheet.frame.height <= AddMachineSheet.size.height)
    // The close button of its header closes it, as Escape does.
    let seen = Seen<AddMachineAction>()
    sheet.onAction = { seen.actions.append($0) }
    #expect(press(sheet, AddMachineID.dismiss) && seen.actions == [.close])
    var closed = 0
    overlay.onCancel = { closed += 1 }
    overlay.cancelOperation(nil)
    #expect(closed == 1)
}
