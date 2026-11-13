import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Extra tests of card A30b. The rules are in the doc comments of
// `Review/ArchivedListView.swift`.

private typealias Look = Theme.Review

@Test func a30b_theDateTextAroundAYearChange() throws {
    let utc = try #require(TimeZone(identifier: "UTC"))
    let posix = Locale(identifier: "en_US_POSIX")
    // 1 Jan 2026 00:00 UTC.
    let startOf2026 = Date(timeIntervalSince1970: 1_767_225_600)
    // 31 Dec 2025 23:00 UTC is another year, so the year shows.
    #expect(ArchivedRow.dateText(archivedMs: 1_767_222_000_000, now: startOf2026, timeZone: utc, locale: posix) == "31 Dec 2025")
    // 1 Jan 2026 00:00 UTC is the year of `now`, so it does not.
    #expect(ArchivedRow.dateText(archivedMs: 1_767_225_600_000, now: startOf2026, timeZone: utc, locale: posix) == "1 Jan")
    #expect(ArchivedRow.dateText(archivedMs: 0, now: startOf2026, timeZone: utc, locale: posix) == "")
}

@MainActor @Test func a30b_aNarrowRowKeepsBothButtonsWhole() throws {
    let view = ArchivedListView(rows: [
        ArchivedRow(id: "w1", name: "A workspace with a name far too long to fit in a narrow rail row", date: "12 Nov")
    ])
    _ = host(view, size: NSSize(width: 240, height: view.preferredHeight))
    let font = Theme.Font.ui(Look.railRowMetaSize, .medium)
    let restore = try #require(find(view, ArchivedListID.restore("w1")))
    let delete = try #require(find(view, ArchivedListID.delete("w1")))
    #expect(isShown(view, ArchivedListID.restore("w1")) && isShown(view, ArchivedListID.delete("w1")))
    #expect(shownText(restore).contains("Restore") && shownText(delete).contains("Delete"))
    // Not cut: the frame holds the whole word.
    #expect(restore.frame.width >= shellTextSize("Restore", font: font).width - 0.5)
    #expect(delete.frame.width >= shellTextSize("Delete", font: font).width - 0.5)
    #expect(restore.frame.maxX <= delete.frame.minX)
    #expect(delete.frame.maxX <= 240 - Look.railRowPaddingX + 0.5)
    #expect(strays(view).isEmpty, "\(strays(view))")
}

@MainActor @Test func a30b_theDeleteFieldKeepsItsTextWhenTheErrorChanges() throws {
    var model = DeleteWorkspaceModel()
    model.workspaceName = "Alpha"
    let sheet = DeleteWorkspaceSheet(model: model)
    _ = host(sheet, size: DeleteWorkspaceSheet.size)
    #expect(type(sheet, DeleteWorkspaceID.name, "Alpha"))
    model.error = "the name does not match"
    sheet.model = model
    sheet.layoutSubtreeIfNeeded()
    #expect(text(sheet, DeleteWorkspaceID.name) == "Alpha")
    #expect(text(sheet, DeleteWorkspaceID.problem) == "the name does not match")
}

@MainActor @Test func a30b_aTrailingSpaceMustBeTyped() throws {
    var model = DeleteWorkspaceModel()
    model.workspaceName = "Beta "
    let sheet = DeleteWorkspaceSheet(model: model)
    let seen = Seen<DeleteWorkspaceAction>()
    sheet.onAction = { seen.actions.append($0) }
    _ = host(sheet, size: DeleteWorkspaceSheet.size)
    // Without the space the name is not the same: "Delete" stays off.
    #expect(type(sheet, DeleteWorkspaceID.name, "Beta") && !isOn(sheet, DeleteWorkspaceID.delete))
    #expect(!press(sheet, DeleteWorkspaceID.delete) && seen.actions.isEmpty)
    // With the space it is exact, and the action carries it.
    #expect(type(sheet, DeleteWorkspaceID.name, "Beta ") && isOn(sheet, DeleteWorkspaceID.delete))
    #expect(press(sheet, DeleteWorkspaceID.delete) && seen.actions == [.delete(name: "Beta ")])
}
