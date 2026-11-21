import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A28a: the pull request sheet. The rules are in
// the doc comments of `Review/PullRequestSheet.swift`.

private typealias Look = Theme.Sheet

private var reference: PullRequestSheetModel {
    var model = PullRequestSheetModel()
    model.draft = PullRequestDraft.make(chatTitles: ["Tie-break rule", "Review before merge", "Tie badge copy"])
    model.branch = "bern/standings-tie-break"
    model.baseBranch = "main"
    model.uncommitted = 3
    return model
}

@MainActor
private final class Bench {
    let sheet: PullRequestSheet
    let seen = Seen<PullRequestSheetAction>()
    private var window: NSWindow?

    init(_ model: PullRequestSheetModel) {
        sheet = PullRequestSheet(model: model)
        sheet.onAction = { [seen] in seen.actions.append($0) }
        window = host(sheet, size: PullRequestSheet.size)
    }

    var body: NSTextView? { find(sheet, PullRequestSheetID.body) as? NSTextView }

    func typeBody(_ text: String) {
        guard let body else { return }
        body.insertText(text, replacementRange: NSRange(location: 0, length: (body.string as NSString).length))
        sheet.layoutSubtreeIfNeeded()
    }

    func set(_ change: (inout PullRequestSheetModel) -> Void) {
        var model = sheet.model
        change(&model)
        sheet.model = model
        sheet.layoutSubtreeIfNeeded()
    }
}

@MainActor @Test func a28a_theSheetOfTheReference() throws {
    let bench = Bench(reference)
    let sheet = bench.sheet
    #expect(PullRequestSheet.size == NSSize(width: 560, height: 480))
    #expect(text(sheet, PullRequestSheetID.heading) == "New pull request" && text(sheet, PullRequestSheetID.branches) == "bern/standings-tie-break into main")
    #expect(text(sheet, PullRequestSheetID.title) == "Tie-break rule")
    let body = try #require(bench.body)
    #expect(body.string == "Made with Bastion.\n\n- `Tie-break rule`\n- `Review before merge`\n- `Tie badge copy`" && !body.isRichText && body.isEditable)
    #expect(!body.isAutomaticQuoteSubstitutionEnabled && !body.isAutomaticDashSubstitutionEnabled && !body.isAutomaticTextReplacementEnabled)
    #expect((find(sheet, PullRequestSheetID.draft) as? NSButton)?.state == .off && shownText(find(sheet, PullRequestSheetID.draft)).contains("Draft"))
    #expect(text(sheet, PullRequestSheetID.uncommitted) == "3 files are not committed: they are not in the pull request." && textColor(sheet, PullRequestSheetID.uncommitted) == Theme.Color.amber)
    #expect(!isShown(sheet, PullRequestSheetID.problem))
    #expect(isOn(sheet, PullRequestSheetID.create) && isOn(sheet, PullRequestSheetID.cancel))
    #expect(shownText(find(sheet, PullRequestSheetID.create)).contains("Create") && shownText(sheet).contains("Title") && shownText(sheet).contains("Description"))
    #expect(sheet.draft == reference.draft)

    // The layout: 24 around, the buttons at the bottom right.
    let size = PullRequestSheet.size
    let heading = topFrame(try #require(find(sheet, PullRequestSheetID.heading)), in: sheet)
    #expect(abs(heading.minX - Look.padding) <= 2.5 && abs(heading.midY - (Look.padding + Look.titleHeight / 2)) <= 1.5)
    let create = topFrame(try #require(find(sheet, PullRequestSheetID.create)), in: sheet)
    let cancel = topFrame(try #require(find(sheet, PullRequestSheetID.cancel)), in: sheet)
    #expect(abs(create.maxX - (size.width - Look.padding)) <= 0.5 && abs(create.maxY - (size.height - Look.padding)) <= 0.5 && abs(create.height - Look.buttonHeight) <= 0.5)
    #expect(abs(cancel.maxX - (create.minX - Look.buttonGap)) <= 0.5 && abs(cancel.minY - create.minY) <= 0.5)
    let title = topFrame(try #require(find(sheet, PullRequestSheetID.title)), in: sheet)
    #expect(abs(title.minX - (Look.padding + Look.fieldPaddingX)) <= 2.5 && abs(title.maxX - (size.width - Look.padding - Look.fieldPaddingX)) <= 2.5)
    let scroll = topFrame(try #require(body.enclosingScrollView), in: sheet)
    let note = topFrame(try #require(find(sheet, PullRequestSheetID.uncommitted)), in: sheet)
    #expect(scroll.minY > title.maxY && scroll.maxY <= note.minY + 0.5 && note.maxY <= create.minY && scroll.height > 150, "\(scroll) \(note)")
    #expect(cutLabels(sheet).isEmpty, "\(cutLabels(sheet))")
    #expect(strays(sheet).isEmpty, "\(strays(sheet))")

    let png = try shoot(sheet, size: size, as: "a28a-pull-request.png")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: 6, y: 6)), Theme.Color.surface))
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: create.minX + 4, y: create.midY)), Theme.Color.text), "the main button")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: cancel.minX + 4, y: cancel.midY)), Theme.Color.raised))
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: Look.padding + 3, y: title.midY)), Theme.Color.raised), "the field of the title")
}

@MainActor @Test func a28a_createSendsWhatTheOwnerTyped() throws {
    let bench = Bench(reference)
    let sheet = bench.sheet
    #expect(type(sheet, PullRequestSheetID.title, "  Count ties as one rank  "))
    bench.typeBody("Fixes the rank of tied members.\n")
    #expect(press(sheet, PullRequestSheetID.draft))
    #expect(bench.seen.actions.isEmpty, "typing and the checkbox send nothing")
    #expect(sheet.draft == PullRequestDraft(title: "  Count ties as one rank  ", body: "Fixes the rank of tied members.\n", isDraft: true))
    #expect(press(sheet, PullRequestSheetID.create))
    #expect(bench.seen.actions == [.create(PullRequestDraft(title: "Count ties as one rank", body: "Fixes the rank of tied members.\n", isDraft: true))])
    #expect(press(sheet, PullRequestSheetID.cancel) && bench.seen.actions.last == .cancel)
    #expect(sheet.model == reference, "the view changes nothing of its model")
}

@MainActor @Test func a28a_aProblemTurnsCreateOffAndSaysWhy() throws {
    let bench = Bench(reference)
    let sheet = bench.sheet
    #expect(type(sheet, PullRequestSheetID.title, "   "))
    #expect(!isOn(sheet, PullRequestSheetID.create) && !isShown(sheet, PullRequestSheetID.problem), "an empty title says nothing")
    #expect(type(sheet, PullRequestSheetID.title, String(repeating: "a", count: 257)))
    #expect(!isOn(sheet, PullRequestSheetID.create) && text(sheet, PullRequestSheetID.problem) == "The title must be 1 to 256 characters, with no control character.")
    #expect(textColor(sheet, PullRequestSheetID.problem) == Theme.Color.del)
    #expect(type(sheet, PullRequestSheetID.title, "Fix"))
    #expect(isOn(sheet, PullRequestSheetID.create) && !isShown(sheet, PullRequestSheetID.problem))
    bench.typeBody(String(repeating: "b", count: 65_537))
    #expect(!isOn(sheet, PullRequestSheetID.create) && text(sheet, PullRequestSheetID.problem) == "The body must be at most 65,536 bytes.")
    #expect(!press(sheet, PullRequestSheetID.create) && bench.seen.actions.isEmpty)
    bench.typeBody("ok")
    #expect(isOn(sheet, PullRequestSheetID.create))
    // The problem line takes its room from the body, not from the buttons.
    #expect(strays(sheet).isEmpty, "\(strays(sheet))")
}

@MainActor @Test func a28a_whileTheHostWorksAndAfterItRefused() throws {
    let bench = Bench(reference)
    let sheet = bench.sheet
    #expect(type(sheet, PullRequestSheetID.title, "My own title"))
    bench.set { $0.isCreating = true }
    #expect(shownText(find(sheet, PullRequestSheetID.create)).contains("Creating…") && !isOn(sheet, PullRequestSheetID.create) && isOn(sheet, PullRequestSheetID.cancel))
    #expect(bench.body?.isEditable == false && (find(sheet, PullRequestSheetID.title) as? NSTextField)?.isEditable == false)
    #expect(text(sheet, PullRequestSheetID.title) == "My own title", "a new model with the same draft keeps what was typed")

    bench.set {
        $0.isCreating = false
        $0.error = "the branch has no commit to propose"
    }
    #expect(text(sheet, PullRequestSheetID.problem) == "the branch has no commit to propose" && isOn(sheet, PullRequestSheetID.create))
    #expect(text(sheet, PullRequestSheetID.title) == "My own title" && bench.seen.actions.isEmpty)
    let (page, size) = blackPage(sheet, size: PullRequestSheet.size, inset: 16)
    try shoot(page, size: size, as: "a28a-error.png")

    // Another draft from the owner of the view replaces the fields.
    bench.set { $0.draft = PullRequestDraft(title: "Other", body: "B", isDraft: true) }
    #expect(text(sheet, PullRequestSheetID.title) == "Other" && bench.body?.string == "B" && (find(sheet, PullRequestSheetID.draft) as? NSButton)?.state == .on)
}

@MainActor @Test func a28a_nothingUncommittedShowsNoLine() {
    var model = reference
    model.uncommitted = 0
    let bench = Bench(model)
    #expect(!isShown(bench.sheet, PullRequestSheetID.uncommitted))
    bench.set { $0.uncommitted = 1 }
    #expect(text(bench.sheet, PullRequestSheetID.uncommitted) == "1 file is not committed: it is not in the pull request.")
}
