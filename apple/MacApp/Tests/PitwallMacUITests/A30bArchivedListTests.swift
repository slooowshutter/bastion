import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A30b: the archived list and the delete sheet.
// The rules are in the doc comments of `Review/ArchivedListView.swift`.

private typealias Look = Theme.Review

/// The open rail of design 15 is 312 wide, with 8 inside at each side.
private let listWidth: CGFloat = 296

private let rows: [ArchivedRow] = [
    ArchivedRow(id: "w1", name: "Police Nationale glossary", date: "12 Nov"),
    ArchivedRow(id: "w2", name: "50+ people challenge", date: "3 Oct", state: .restoring),
    ArchivedRow(id: "w3", name: "Blend replacement with a name that is far too long for a row", date: "28 Sep 2025", state: .failed("the branch has new commits since the archive: make a new workspace from it")),
    ArchivedRow(id: "w4", name: "", date: "", state: .deleting),
]

@Test func a30b_theDateOfARow() throws {
    let utc = try #require(TimeZone(identifier: "UTC"))
    let posix = Locale(identifier: "en_US_POSIX")
    // 12 Nov 2026 14:00 UTC.
    let now = Date(timeIntervalSince1970: 1_794_492_000)
    #expect(ArchivedRow.dateText(archivedMs: 1_794_492_000_000, now: now, timeZone: utc, locale: posix) == "12 Nov")
    #expect(ArchivedRow.dateText(archivedMs: 1_794_492_000_000 - 400 * 86_400_000, now: now, timeZone: utc, locale: posix) == "8 Oct 2025")
    #expect(ArchivedRow.dateText(archivedMs: 0, now: now, timeZone: utc, locale: posix) == "")
    // The day is the day of the time zone.
    let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
    #expect(ArchivedRow.dateText(archivedMs: 1_794_492_000_000 + 2 * 3_600_000, now: now, timeZone: tokyo, locale: posix) == "13 Nov")
}

@MainActor @Test func a30b_theArchivedGroup() throws {
    let view = ArchivedListView(rows: rows)
    let seen = Seen<ArchivedListAction>()
    view.onAction = { seen.actions.append($0) }
    let height = Look.groupTop + Look.groupHeadHeight + Look.groupHeadBottom + 4 * Look.railRowHeight
    #expect(abs(view.preferredHeight - height) <= 0.5 && abs(view.intrinsicContentSize.height - height) <= 0.5)
    let window = host(view, size: NSSize(width: listWidth, height: view.preferredHeight))
    _ = window

    #expect(text(view, ArchivedListID.head) == "Archived" && text(view, ArchivedListID.count) == "4")
    #expect(textColor(view, ArchivedListID.head) == Theme.Color.mute && textColor(view, ArchivedListID.count) == Theme.Color.faint)
    let head = topFrame(try #require(find(view, ArchivedListID.head)), in: view)
    let count = topFrame(try #require(find(view, ArchivedListID.count)), in: view)
    #expect(abs(head.minX - Look.groupHeadPaddingX) <= 2.5 && abs(count.maxX - (listWidth - Look.groupHeadPaddingX)) <= 2.5 && head.minY >= Look.groupTop - 1)

    let first = topFrame(try #require(find(view, ArchivedListID.row("w1"))), in: view)
    let second = topFrame(try #require(find(view, ArchivedListID.row("w2"))), in: view)
    #expect(abs(first.minY - (Look.groupTop + Look.groupHeadHeight + Look.groupHeadBottom)) <= 0.5 && abs(first.height - Look.railRowHeight) <= 0.5 && abs(second.minY - first.maxY) <= 0.5)
    #expect(abs(first.width - listWidth) <= 0.5)

    // An archived row: its name, its date and its two buttons.
    #expect(text(view, ArchivedListID.name("w1")) == "Police Nationale glossary" && textColor(view, ArchivedListID.name("w1")) == Theme.Color.soft)
    #expect(text(view, ArchivedListID.meta("w1")) == "12 Nov" && textColor(view, ArchivedListID.meta("w1")) == Theme.Color.mute)
    #expect(shownText(find(view, ArchivedListID.restore("w1"))).contains("Restore") && shownText(find(view, ArchivedListID.delete("w1"))).contains("Delete"))
    let delete = topFrame(try #require(find(view, ArchivedListID.delete("w1"))), in: view)
    let restore = topFrame(try #require(find(view, ArchivedListID.restore("w1"))), in: view)
    let meta = topFrame(try #require(find(view, ArchivedListID.meta("w1"))), in: view)
    #expect(abs(delete.maxX - (listWidth - Look.railRowPaddingX)) <= 2.5 && restore.maxX <= delete.minX && meta.maxX <= restore.minX, "\(meta) \(restore) \(delete)")

    // A restore that runs has no button.
    #expect(text(view, ArchivedListID.meta("w2")) == "Restoring…" && !isShown(view, ArchivedListID.restore("w2")) && !isShown(view, ArchivedListID.delete("w2")))
    #expect(text(view, ArchivedListID.meta("w4")) == "Deleting…" && text(view, ArchivedListID.name("w4")) == "New workspace" && !isShown(view, ArchivedListID.restore("w4")))
    // A failure: its text in `del`, and both buttons again.
    #expect(text(view, ArchivedListID.meta("w3"))?.hasPrefix("the branch has new commits") == true && textColor(view, ArchivedListID.meta("w3")) == Theme.Color.del)
    #expect(find(view, ArchivedListID.meta("w3"))?.toolTip == "the branch has new commits since the archive: make a new workspace from it")
    #expect(isOn(view, ArchivedListID.restore("w3")) && isOn(view, ArchivedListID.delete("w3")))
    #expect(!isCut(view, ArchivedListID.name("w1")) && strays(view).isEmpty, "\(strays(view))")

    #expect(press(view, ArchivedListID.restore("w1")) && press(view, ArchivedListID.delete("w3")))
    #expect(seen.actions == [.restore("w1"), .delete("w3")] && view.rows == rows)

    // On `surface`, as in the open rail.
    let page = TopDownView(frame: NSRect(x: 0, y: 0, width: listWidth + 16, height: height + 16))
    page.wantsLayer = true
    page.layer?.backgroundColor = Theme.Color.surface.cgColor
    view.frame = NSRect(x: 8, y: 8, width: listWidth, height: height)
    page.addSubview(view)
    let png = try shoot(page, size: page.frame.size, as: "a30b-archived.png")
    #expect(inkShare(of: png, background: Theme.Color.surface) > 0.02)
}

@MainActor @Test func a30b_noArchivedWorkspaceTakesNoRoom() {
    let view = ArchivedListView(rows: [])
    #expect(view.preferredHeight == 0 && !isShown(view, ArchivedListID.head))
    view.rows = [rows[0]]
    #expect(abs(view.preferredHeight - (Look.groupTop + Look.groupHeadHeight + Look.groupHeadBottom + Look.railRowHeight)) <= 0.5)
    view.frame.size = NSSize(width: listWidth, height: view.preferredHeight)
    view.layoutSubtreeIfNeeded()
    #expect(text(view, ArchivedListID.count) == "1" && isShown(view, ArchivedListID.row("w1")))
}

@MainActor @Test func a30b_deleteNeedsTheTypedName() throws {
    var model = DeleteWorkspaceModel()
    model.workspaceName = "Police Nationale glossary"
    let sheet = DeleteWorkspaceSheet(model: model)
    let seen = Seen<DeleteWorkspaceAction>()
    sheet.onAction = { seen.actions.append($0) }
    let window = host(sheet, size: DeleteWorkspaceSheet.size)
    _ = window
    let size = DeleteWorkspaceSheet.size
    #expect(text(sheet, DeleteWorkspaceID.heading) == "Delete Police Nationale glossary?" && text(sheet, DeleteWorkspaceID.text) == DeleteWorkspaceSheet.warning)
    #expect(DeleteWorkspaceSheet.warning.contains("Its branch stays.") && DeleteWorkspaceSheet.warning.contains("cannot be undone"))
    #expect(text(sheet, DeleteWorkspaceID.label) == "Type the name of the workspace to delete it" && text(sheet, DeleteWorkspaceID.name) == "")
    #expect(!isOn(sheet, DeleteWorkspaceID.delete) && isOn(sheet, DeleteWorkspaceID.cancel) && !isShown(sheet, DeleteWorkspaceID.problem))
    let delete = topFrame(try #require(find(sheet, DeleteWorkspaceID.delete)), in: sheet)
    let cancel = topFrame(try #require(find(sheet, DeleteWorkspaceID.cancel)), in: sheet)
    #expect(abs(delete.maxX - (size.width - Theme.Sheet.padding)) <= 0.5 && abs(delete.maxY - (size.height - Theme.Sheet.padding)) <= 0.5 && abs(cancel.maxX - (delete.minX - Theme.Sheet.buttonGap)) <= 0.5)
    #expect(strays(sheet).isEmpty, "\(strays(sheet))")
    try shoot(sheet, size: size, as: "a30b-delete-off.png")

    for wrong in ["Police", "police nationale glossary", "Police Nationale glossary ", " Police Nationale glossary"] {
        #expect(type(sheet, DeleteWorkspaceID.name, wrong) && !isOn(sheet, DeleteWorkspaceID.delete), "\(wrong)")
    }
    #expect(!press(sheet, DeleteWorkspaceID.delete) && seen.actions.isEmpty)
    #expect(type(sheet, DeleteWorkspaceID.name, "Police Nationale glossary") && isOn(sheet, DeleteWorkspaceID.delete))
    let png = try shoot(sheet, size: size, as: "a30b-delete.png")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: delete.minX + 4, y: delete.midY)), Theme.Color.del))
    #expect(seen.actions.isEmpty, "typing sends nothing, also with Return")
    #expect(press(sheet, DeleteWorkspaceID.delete) && seen.actions == [.delete(name: "Police Nationale glossary")])

    model.isDeleting = true
    sheet.model = model
    sheet.layoutSubtreeIfNeeded()
    #expect(shownText(find(sheet, DeleteWorkspaceID.delete)).contains("Deleting…") && !isOn(sheet, DeleteWorkspaceID.delete) && !isOn(sheet, DeleteWorkspaceID.cancel))
    #expect(text(sheet, DeleteWorkspaceID.name) == "Police Nationale glossary", "a new model keeps what was typed")
    model.isDeleting = false
    model.error = "the name does not match"
    sheet.model = model
    sheet.layoutSubtreeIfNeeded()
    #expect(text(sheet, DeleteWorkspaceID.problem) == "the name does not match" && isOn(sheet, DeleteWorkspaceID.delete) && isOn(sheet, DeleteWorkspaceID.cancel))
    #expect(press(sheet, DeleteWorkspaceID.cancel) && seen.actions.last == .cancel)

    // A workspace with no name can never be deleted by an empty field.
    let nameless = DeleteWorkspaceSheet(model: DeleteWorkspaceModel())
    #expect(!isOn(nameless, DeleteWorkspaceID.delete))
}
