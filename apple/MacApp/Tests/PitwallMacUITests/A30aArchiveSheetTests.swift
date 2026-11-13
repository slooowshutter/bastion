import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A30a: the archive sheet. The rules are in the
// doc comments of `Review/ArchiveSheet.swift` and of `ArchivePlan`.

private typealias Look = Theme.Sheet

private let lost: [LostEntry] = [
    LostEntry(path: ".env", bytes: 412, reason: .changedCopy),
    LostEntry(path: "data/cache/", bytes: 52_000_000, reason: .ignored),
    LostEntry(path: "data/big.bin", bytes: 1_073_741_824, reason: .tooLarge),
    LostEntry(path: "tools/vendored/", bytes: 3_400_000, reason: .nestedRepo),
    LostEntry(path: "…", bytes: 7_000, reason: .ignored, count: 12),
]

private var reference: ArchiveSheetModel {
    var model = ArchiveSheetModel()
    model.workspaceName = "Standings tie-break"
    model.plan = ArchivePlan(entries: lost)
    model.runningChats = ["Tie-break rule", ""]
    model.liveTerminals = ["dev server"]
    return model
}

@MainActor
private final class Bench {
    let sheet: ArchiveSheet
    let seen = Seen<ArchiveSheetAction>()
    private var window: NSWindow?

    init(_ model: ArchiveSheetModel) {
        sheet = ArchiveSheet(model: model)
        sheet.onAction = { [seen] in seen.actions.append($0) }
        window = host(sheet, size: ArchiveSheet.size)
    }

    func set(_ change: (inout ArchiveSheetModel) -> Void) {
        var model = sheet.model
        change(&model)
        sheet.model = model
        sheet.layoutSubtreeIfNeeded()
    }
}

@Test func a30a_whatAnArchiveStops() {
    var model = ArchiveSheetModel()
    #expect(model.stopsText == "")
    model.runningChats = ["Tie-break rule"]
    #expect(model.stopsText == "This stops 1 chat that runs (Tie-break rule).")
    model.runningChats = ["Tie-break rule", ""]
    model.liveTerminals = ["dev server"]
    #expect(model.stopsText == "This stops 2 chats that run (Tie-break rule, New chat) and 1 terminal (dev server).")
    model.runningChats = []
    model.liveTerminals = ["dev server", "zsh"]
    #expect(model.stopsText == "This stops 2 terminals (dev server, zsh).")
}

@MainActor @Test func a30a_theSheetOfAnArchive() throws {
    let bench = Bench(reference)
    let sheet = bench.sheet
    #expect(ArchiveSheet.size == NSSize(width: 600, height: 560))
    #expect(text(sheet, ArchiveSheetID.heading) == "Archive Standings tie-break?" && text(sheet, ArchiveSheetID.text) == ArchiveSheet.explanation)
    #expect(text(sheet, ArchiveSheetID.stops) == "This stops 2 chats that run (Tie-break rule, New chat) and 1 terminal (dev server)." && textColor(sheet, ArchiveSheetID.stops) == Theme.Color.amber)
    #expect(text(sheet, ArchiveSheetID.listHeading) == "The checkpoint does not keep these. Choose for each:" && !isShown(sheet, ArchiveSheetID.loading))
    #expect(text(sheet, ArchiveSheetID.summary) == "16 kept with the archive" && text(sheet, ArchiveSheetID.warning) == ArchiveSheet.warning && !isShown(sheet, ArchiveSheetID.problem))

    // One row for each entry, with its reason, its size and its menu.
    #expect(text(sheet, ArchiveSheetID.name("data/big.bin")) == "data/big.bin")
    #expect(text(sheet, ArchiveSheetID.detail("data/big.bin")) == "Too large for a checkpoint · \(ByteCountFormatter.string(fromByteCount: 1_073_741_824, countStyle: .file))")
    #expect(text(sheet, ArchiveSheetID.detail(".env"))?.hasPrefix("A changed copy of a project file · ") == true)
    #expect(text(sheet, ArchiveSheetID.name("…")) == "12 more entries")
    let first = topFrame(try #require(find(sheet, ArchiveSheetID.row(".env"))), in: sheet)
    let second = topFrame(try #require(find(sheet, ArchiveSheetID.row("data/cache/"))), in: sheet)
    #expect(abs(first.height - Look.tallRowHeight) <= 0.5 && abs(second.minY - first.maxY) <= 1.5 && abs(first.minX - Look.padding) <= 0.5 && abs(first.width - (ArchiveSheet.size.width - 2 * Look.padding)) <= 0.5)

    let menu = try #require(menuOf(sheet, ArchiveSheetID.choice("data/big.bin")))
    #expect(choiceItems(menu).map(\.id) == ["moveToShared", "keep", "delete"])
    #expect(choiceItems(menu).map(\.item.title) == ["Move to a shared folder", "Keep with the archive", "Delete"])
    #expect((find(sheet, ArchiveSheetID.choice("data/big.bin")) as? NSPopUpButton)?.selectedItem?.representedObject as? String == "keep")
    #expect(choiceItems(menuOf(sheet, ArchiveSheetID.choice(".env"))).map(\.id) == ["keep", "delete"])
    #expect(choiceItems(menuOf(sheet, ArchiveSheetID.choice("…"))).map(\.id) == ["keep"] && !isOn(sheet, ArchiveSheetID.choice("…")))
    #expect(isOn(sheet, ArchiveSheetID.choice(".env")))
    let popup = topFrame(try #require(find(sheet, ArchiveSheetID.choice(".env"))), in: sheet)
    #expect(abs(popup.maxX - (ArchiveSheet.size.width - Look.padding - Look.fieldPaddingX)) <= 2.5 && abs(popup.width - Look.rowMenuWidth) <= 0.5 && abs(popup.midY - first.midY) <= 1.5)

    // The buttons.
    #expect(shownText(find(sheet, ArchiveSheetID.archive)).contains("Archive") && isOn(sheet, ArchiveSheetID.archive) && isOn(sheet, ArchiveSheetID.cancel))
    let archive = topFrame(try #require(find(sheet, ArchiveSheetID.archive)), in: sheet)
    let cancel = topFrame(try #require(find(sheet, ArchiveSheetID.cancel)), in: sheet)
    #expect(abs(archive.maxX - (ArchiveSheet.size.width - Look.padding)) <= 0.5 && abs(archive.maxY - (ArchiveSheet.size.height - Look.padding)) <= 0.5)
    #expect(abs(cancel.maxX - (archive.minX - Look.buttonGap)) <= 0.5)
    #expect(cutLabels(sheet).isEmpty, "\(cutLabels(sheet))")
    #expect(strays(sheet).isEmpty, "\(strays(sheet))")

    let png = try shoot(sheet, size: ArchiveSheet.size, as: "a30a-archive.png")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: 6, y: 6)), Theme.Color.surface))
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: archive.minX + 4, y: archive.midY)), Theme.Color.text), "the main button")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: Look.padding + 3, y: first.midY)), Theme.Color.raised), "the list is on `raised`")
}

@MainActor @Test func a30a_aChoiceSendsAnActionAndTheModelDecides() throws {
    let bench = Bench(reference)
    let sheet = bench.sheet
    #expect(pickItem(menuOf(sheet, ArchiveSheetID.choice("data/big.bin")), "moveToShared"))
    #expect(pickItem(menuOf(sheet, ArchiveSheetID.choice(".env")), "delete"))
    #expect(bench.seen.actions == [.choose(path: "data/big.bin", choice: .moveToShared), .choose(path: ".env", choice: .delete)])
    #expect(sheet.model == reference, "the view changes nothing itself")
    #expect((find(sheet, ArchiveSheetID.choice("data/big.bin")) as? NSPopUpButton)?.selectedItem?.representedObject as? String == "keep")

    // The owner of the view answers with the new plan.
    bench.set {
        $0.plan?.choose(.moveToShared, for: "data/big.bin")
        $0.plan?.choose(.delete, for: ".env")
    }
    #expect((find(sheet, ArchiveSheetID.choice("data/big.bin")) as? NSPopUpButton)?.selectedItem?.representedObject as? String == "moveToShared")
    #expect((find(sheet, ArchiveSheetID.choice("data/cache/")) as? NSPopUpButton)?.selectedItem?.representedObject as? String == "moveToShared", "the top folder moves whole")
    let size = ByteCountFormatter.string(fromByteCount: 412, countStyle: .file)
    #expect(text(sheet, ArchiveSheetID.summary) == "13 kept with the archive · 2 moved to a shared folder · 1 deleted for good (\(size))")
    #expect(shownText(find(sheet, ArchiveSheetID.archive)).contains("Archive and delete 1"))
    let archive = topFrame(try #require(find(sheet, ArchiveSheetID.archive)), in: sheet)
    let png = try shoot(sheet, size: ArchiveSheet.size, as: "a30a-delete.png")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: archive.minX + 4, y: archive.midY)), Theme.Color.del), "a button that destroys")

    #expect(press(sheet, ArchiveSheetID.archive))
    #expect(bench.seen.actions.last == .archive(try #require(sheet.model.plan).choices))
    #expect(press(sheet, ArchiveSheetID.cancel) && bench.seen.actions.last == .cancel)
}

@MainActor @Test func a30a_beforeThePreviewWhileItRunsAndAfterARefusal() throws {
    var model = reference
    model.plan = nil
    let bench = Bench(model)
    let sheet = bench.sheet
    #expect(text(sheet, ArchiveSheetID.loading) == "Looking at the files…" && isShown(sheet, ArchiveSheetID.loading))
    #expect(!isOn(sheet, ArchiveSheetID.archive) && isOn(sheet, ArchiveSheetID.cancel) && !isShown(sheet, ArchiveSheetID.summary) && !isShown(sheet, ArchiveSheetID.listHeading))
    #expect(findAll(sheet, prefix: "archive.row.").isEmpty)

    bench.set {
        $0.plan = ArchivePlan(entries: lost)
        $0.isArchiving = true
    }
    #expect(shownText(find(sheet, ArchiveSheetID.archive)).contains("Archiving…") && !isOn(sheet, ArchiveSheetID.archive) && !isOn(sheet, ArchiveSheetID.cancel))
    #expect(!isOn(sheet, ArchiveSheetID.choice(".env")))

    bench.set {
        $0.isArchiving = false
        $0.error = "files changed since the preview"
    }
    #expect(text(sheet, ArchiveSheetID.problem) == "files changed since the preview" && textColor(sheet, ArchiveSheetID.problem) == Theme.Color.del && isOn(sheet, ArchiveSheetID.archive))
    #expect(strays(sheet).isEmpty, "\(strays(sheet))")
}

@MainActor @Test func a30a_nothingLostAndNothingStopped() throws {
    var model = ArchiveSheetModel()
    model.workspaceName = "Admin charts"
    model.plan = ArchivePlan(entries: [])
    let bench = Bench(model)
    let sheet = bench.sheet
    #expect(!isShown(sheet, ArchiveSheetID.stops) && !isShown(sheet, ArchiveSheetID.listHeading) && findAll(sheet, prefix: "archive.row.").isEmpty)
    #expect(text(sheet, ArchiveSheetID.summary) == "Nothing is lost: the checkpoint keeps every file." && isOn(sheet, ArchiveSheetID.archive))
    #expect(press(sheet, ArchiveSheetID.archive) && bench.seen.actions == [.archive([])])
    try shoot(sheet, size: ArchiveSheet.size, as: "a30a-nothing.png")
}

@MainActor @Test func a30a_aLongListScrollsInsideTheSheet() throws {
    var model = reference
    model.plan = ArchivePlan(entries: (0..<200).map { LostEntry(path: "ignored/folder-with-a-rather-long-name-\($0)/", bytes: UInt64($0) * 1_000, reason: .ignored) })
    let bench = Bench(model)
    let sheet = bench.sheet
    let archive = topFrame(try #require(find(sheet, ArchiveSheetID.archive)), in: sheet)
    let row = try #require(find(sheet, ArchiveSheetID.row("ignored/folder-with-a-rather-long-name-0/")))
    let scroll = topFrame(try #require(row.enclosingScrollView), in: sheet)
    #expect(scroll.maxY < archive.minY && scroll.height > 120, "\(scroll)")
    #expect(find(sheet, ArchiveSheetID.row("ignored/folder-with-a-rather-long-name-199/")) != nil)
    #expect(strays(sheet).isEmpty, "\(strays(sheet))")
}
