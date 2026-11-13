import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Extra tests of card A30a: what the archive sheet does while an archive is
// on its way.

private let a30aExtraLost: [LostEntry] = [
    LostEntry(path: ".env", bytes: 412, reason: .changedCopy),
    LostEntry(path: "data/cache/", bytes: 52_000_000, reason: .ignored),
]

@MainActor @Test func a30a_aMenuIsOffWhileArchiving() throws {
    var model = ArchiveSheetModel()
    model.workspaceName = "Standings tie-break"
    model.plan = ArchivePlan(entries: a30aExtraLost)
    let sheet = ArchiveSheet(model: model)
    _ = host(sheet, size: ArchiveSheet.size)

    #expect(isOn(sheet, ArchiveSheetID.choice("data/cache/")))
    #expect(isOn(sheet, ArchiveSheetID.choice(".env")))

    var archiving = model
    archiving.isArchiving = true
    sheet.model = archiving
    sheet.layoutSubtreeIfNeeded()

    #expect(!isOn(sheet, ArchiveSheetID.choice("data/cache/")))
    #expect(!isOn(sheet, ArchiveSheetID.choice(".env")))
    #expect(!isOn(sheet, ArchiveSheetID.archive))
    #expect(!isOn(sheet, ArchiveSheetID.cancel))
    #expect(text(sheet, ArchiveSheetID.archive) == "Archiving…")
}
