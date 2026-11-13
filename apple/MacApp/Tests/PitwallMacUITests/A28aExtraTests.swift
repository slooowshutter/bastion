import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Unit tests of card A28a that the acceptance tests do not reach. The rules
// are in the doc comments of `Review/PullRequestSheet.swift`.

private var a28aModel: PullRequestSheetModel {
    var model = PullRequestSheetModel()
    model.draft = PullRequestDraft.make(chatTitles: ["Tie-break rule", "Review before merge"])
    model.branch = "bern/standings-tie-break"
    model.baseBranch = "main"
    model.uncommitted = 2
    return model
}

@MainActor
private final class A28aBench {
    let sheet: PullRequestSheet
    let seen = Seen<PullRequestSheetAction>()
    private var window: NSWindow?

    init(_ model: PullRequestSheetModel) {
        sheet = PullRequestSheet(model: model)
        sheet.onAction = { [seen] in seen.actions.append($0) }
        window = host(sheet, size: PullRequestSheet.size)
    }

    func set(_ change: (inout PullRequestSheetModel) -> Void) {
        var model = sheet.model
        change(&model)
        sheet.model = model
        sheet.layoutSubtreeIfNeeded()
    }
}

@MainActor @Test func a28a_theCheckboxKeepsItsStateWhenTheErrorChanges() {
    let bench = A28aBench(a28aModel)
    let sheet = bench.sheet
    #expect(press(sheet, PullRequestSheetID.draft))
    #expect((find(sheet, PullRequestSheetID.draft) as? NSButton)?.state == .on)

    bench.set { $0.error = "the host refused" }
    #expect((find(sheet, PullRequestSheetID.draft) as? NSButton)?.state == .on, "a new error does not touch the draft mark")
    #expect(isShown(sheet, PullRequestSheetID.problem))
    #expect(sheet.draft.isDraft, "the checkbox is part of what the fields hold")
}

@MainActor @Test func a28a_cancelWorksWhileTheHostWorks() {
    let bench = A28aBench(a28aModel)
    let sheet = bench.sheet
    bench.set { $0.isCreating = true }
    #expect(isOn(sheet, PullRequestSheetID.cancel))
    #expect(!isOn(sheet, PullRequestSheetID.create))
    #expect(press(sheet, PullRequestSheetID.cancel))
    #expect(bench.seen.actions == [.cancel])
}

@MainActor @Test func a28a_theTitleSitsCenteredAndLinesUpWithTheBody() throws {
    let bench = A28aBench(a28aModel)
    let sheet = bench.sheet
    let title = try #require(find(sheet, PullRequestSheetID.title) as? NSTextField)
    let body = try #require(find(sheet, PullRequestSheetID.body) as? NSTextView)
    let box = try #require(title.superview)
    let cell = try #require(title.cell)
    let line = title.convert(cell.titleRect(forBounds: title.bounds), to: sheet)

    let boxInSheet = box.convert(box.bounds, to: sheet)
    #expect(abs(line.midY - boxInSheet.midY) <= 1, "the one line is centered in its box: \(line) \(boxInSheet)")

    let bodyLeft = body.convert(NSPoint.zero, to: sheet).x + body.textContainerInset.width
    #expect(abs(line.minX - bodyLeft) <= 1, "the title's text starts at the body's text: \(line.minX) \(bodyLeft)")
}
