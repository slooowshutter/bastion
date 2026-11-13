import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Acceptance tests of card A26c: the editor. The rules are in the doc
// comments of `Code/EditorView.swift`. It needs the cards A26a and A26b.

private typealias Look = Theme.Review

private let paneSize = NSSize(
    width: Theme.Metric.referenceSize.width - Theme.Metric.railWidth - Theme.Metric.iconBarWidth,
    height: Theme.Metric.referenceSize.height - Theme.Metric.headerHeight)

private let revisionA = String(repeating: "a1", count: 32)
private let revisionB = String(repeating: "b2", count: 32)

private func document(_ text: String = a26SampleCode, revision: String = revisionA, path: String = "web/lib/scoring/score-fight.ts") -> EditorDocument {
    EditorDocument(path: path, revision: revision, text: text, lineEnds: .lf, hasBOM: false, readOnly: nil)
}

private var reference: EditorModel {
    var model = EditorModel()
    model.document = document()
    model.hostName = "Home Mac"
    model.hostColorHex = "#4ade80"
    return model
}

@MainActor
private final class Bench {
    let view: EditorView
    let seen = Seen<EditorAction>()
    private var window: NSWindow?

    init(_ model: EditorModel, size: NSSize = paneSize) {
        view = EditorView(model: model)
        view.onAction = { [seen] in seen.actions.append($0) }
        window = host(view, size: size)
    }

    var code: CodeView? { find(view, EditorID.code) as? CodeView }
    var codeText: NSTextView? { code.flatMap { find($0, CodeViewID.text) as? NSTextView } }

    /// Types at the end of the file.
    func type(_ text: String) {
        guard let codeText else { return }
        codeText.insertText(text, replacementRange: NSRange(location: (codeText.string as NSString).length, length: 0))
        view.layoutSubtreeIfNeeded()
    }

    func set(_ change: (inout EditorModel) -> Void) {
        var model = view.model
        change(&model)
        view.model = model
        view.layoutSubtreeIfNeeded()
    }

    func key(_ characters: String, _ flags: NSEvent.ModifierFlags = .command) -> Bool {
        keyEvent(characters, flags).map(view.handleKey) ?? false
    }
}

@MainActor @Test func a26c_theEditorOfAFile() throws {
    let bench = Bench(reference)
    let view = bench.view
    let code = try #require(bench.code)
    #expect(code.text == a26SampleCode && code.isEditable && code.language == .typescript)
    #expect(view.text == a26SampleCode && !view.isDirty && bench.seen.actions.isEmpty)
    #expect(text(view, EditorID.path) == "web/lib/scoring/score-fight.ts")
    #expect(isShown(view, EditorID.save) && !isOn(view, EditorID.save), "nothing to save yet")
    #expect(shownText(find(view, EditorID.save)).contains("Save") && isOn(view, EditorID.close))
    #expect(!isShown(view, EditorID.notice) && !isShown(view, EditorID.conflict) && !isShown(view, EditorID.reload))
    #expect(text(view, EditorID.language) == "TypeScript" && text(view, EditorID.lineEnds) == "LF" && text(view, EditorID.state) == "Saved on Home Mac")
    #expect(shownText(view).contains("UTF-8"))

    // The code is between the head and the foot, over the whole width.
    let frame = topFrame(code, in: view)
    #expect(abs(frame.minY - Look.peekHeadHeight) <= 1.5 && abs(frame.maxY - (paneSize.height - Look.peekFootHeight)) <= 1.5 && abs(frame.width - paneSize.width) <= 0.5)
    let save = topFrame(try #require(find(view, EditorID.save)), in: view)
    let closeButton = topFrame(try #require(find(view, EditorID.close)), in: view)
    #expect(abs(closeButton.maxX - (paneSize.width - Look.peekHeadPaddingRight)) <= 1.5 && abs(closeButton.minX - save.maxX - Look.peekButtonsGap) <= 1)
    #expect(abs(save.height - Look.peekButtonHeight) <= 0.5)
    #expect(cutLabels(view).isEmpty, "\(cutLabels(view))")
    #expect(strays(view).isEmpty, "\(strays(view))")

    let png = try shoot(view, size: paneSize, as: "a26c-editor.png")
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: paneSize.width / 2, y: 4)), Theme.Color.surface))
    #expect(close(Snapshotter.color(in: png, at: NSPoint(x: paneSize.width - 80, y: paneSize.height / 2)), Theme.Color.bg))
    #expect(press(view, EditorID.close) && bench.seen.actions == [.close])
}

@MainActor @Test func a26c_typingMakesTheTextDirtyAndSaveSendsIt() throws {
    let bench = Bench(reference)
    let view = bench.view
    #expect(!bench.key("s") || bench.seen.actions.isEmpty, "a clean text is not saved")
    #expect(bench.seen.actions.isEmpty)

    bench.type("// more\n")
    let typed = a26SampleCode + "// more\n"
    #expect(view.text == typed && view.isDirty && bench.seen.actions == [.dirtyChanged(true)])
    #expect(text(view, EditorID.state) == "Edited" && isOn(view, EditorID.save))
    bench.type("x")
    #expect(bench.seen.actions == [.dirtyChanged(true)], "one action when it becomes dirty, not one for each key")

    #expect(bench.key("s") && bench.seen.actions.last == .save(typed + "x"))
    #expect(press(view, EditorID.save) && bench.seen.actions.suffix(2) == [.save(typed + "x"), .save(typed + "x")])
    #expect(view.model == reference, "the view changes nothing itself")

    // While the save is on its way, a second one is not sent.
    let count = bench.seen.actions.count
    bench.set { $0.isSaving = true }
    #expect(shownText(find(view, EditorID.save)).contains("Saving…") && !isOn(view, EditorID.save) && text(view, EditorID.state) == "Saving…")
    _ = bench.key("s")
    #expect(bench.seen.actions.count == count && view.text == typed + "x")

    // The host wrote it: the document is the saved text with its new revision.
    let codeText = try #require(bench.codeText)
    codeText.setSelectedRange(NSRange(location: 5, length: 0))
    bench.set {
        $0.isSaving = false
        $0.document = document(typed + "x", revision: revisionB)
    }
    #expect(!view.isDirty && text(view, EditorID.state) == "Saved on Home Mac" && !isOn(view, EditorID.save))
    #expect(codeText.selectedRange() == NSRange(location: 5, length: 0), "the cursor stays where the owner was")
    #expect(bench.seen.actions.count == count, "a new model sends nothing")

    // The owner takes the last character away again... and puts it back: dirty, then clean.
    codeText.insertText("", replacementRange: NSRange(location: (codeText.string as NSString).length - 1, length: 1))
    codeText.insertText("x", replacementRange: NSRange(location: (codeText.string as NSString).length, length: 0))
    #expect(bench.seen.actions.suffix(2) == [.dirtyChanged(true), .dirtyChanged(false)] && !view.isDirty)
}

@MainActor @Test func a26c_aFileThatIsReadOnlySaysWhy() throws {
    var model = reference
    model.document = EditorDocument(path: "logo.png", revision: revisionA, text: "", lineEnds: .lf, hasBOM: false, readOnly: .binary)
    let bench = Bench(model)
    let view = bench.view
    #expect(text(view, EditorID.notice) == "Read-only: a binary file." && textColor(view, EditorID.notice) == Theme.Color.soft)
    #expect(bench.code?.isEditable == false && !isOn(view, EditorID.save) && !isShown(view, EditorID.reload))
    bench.type("x")
    _ = bench.key("s")
    #expect(bench.seen.actions.isEmpty && view.text.isEmpty)
    #expect(text(view, EditorID.language) == "Plain text" && text(view, EditorID.state) == "Home Mac" && !shownText(view).contains("UTF-8"))
    // The notice is between the head and the code.
    let notice = topFrame(try #require(find(view, EditorID.notice)), in: view)
    let code = topFrame(try #require(bench.code), in: view)
    #expect(notice.minY >= Look.peekHeadHeight && notice.maxY <= Look.peekHeadHeight + Theme.Code.noticeHeight + 1 && abs(code.minY - (Look.peekHeadHeight + Theme.Code.noticeHeight)) <= 1.5)
    #expect(abs(notice.minX - Theme.Code.noticePaddingX) <= 2)

    bench.set { $0.document?.readOnly = .tooLarge }
    #expect(text(view, EditorID.notice) == "Read-only: the file is larger than 512 KB. This is its first part.")
    bench.set { $0.document?.readOnly = .notUTF8 }
    #expect(text(view, EditorID.notice) == "Read-only: the file is not UTF-8 text.")

    // No document yet: empty, and nothing to edit.
    let empty = Bench(EditorModel())
    #expect(empty.code?.isEditable == false && empty.view.text.isEmpty && !empty.view.isDirty && !isOn(empty.view, EditorID.save))
}

@MainActor @Test func a26c_aChangeOnDiskDoesNotReplaceTheTextOfTheOwner() throws {
    let bench = Bench(reference)
    let view = bench.view
    bench.type("mine")
    bench.set { $0.diskChanged = true }
    #expect(text(view, EditorID.notice) == "Changed on disk. Reload, or keep yours and save over it" && textColor(view, EditorID.notice) == Theme.Color.amber)
    #expect(view.text == a26SampleCode + "mine" && view.isDirty)
    #expect(press(view, EditorID.reload) && bench.seen.actions.last == .reload)
    #expect(view.text == a26SampleCode + "mine", "the view reloads nothing itself")
    let notice = topFrame(try #require(find(view, EditorID.notice)), in: view)
    let reload = topFrame(try #require(find(view, EditorID.reload)), in: view)
    #expect(abs(reload.minX - notice.maxX - Theme.Code.noticeGap) <= 2 && abs(reload.height - Look.chipHeight) <= 0.5)
    try shoot(view, size: paneSize, as: "a26c-changed.png")

    // A clean text can be saved over the change too: the host answers with the conflict.
    let clean = Bench(reference)
    clean.set { $0.diskChanged = true }
    #expect(isOn(clean.view, EditorID.save) && clean.key("s") && clean.seen.actions == [.save(a26SampleCode)])

    // The owner reloads: the new document replaces his text.
    bench.set {
        $0.diskChanged = false
        $0.document = document("theirs\n", revision: revisionB)
    }
    #expect(view.text == "theirs\n" && !view.isDirty && !isShown(view, EditorID.notice))
}

@MainActor @Test func a26c_aConflictShowsBothTextsAndTwoChoices() throws {
    let bench = Bench(reference)
    let view = bench.view
    bench.type("// mine\n")
    let mine = a26SampleCode + "// mine\n"
    bench.seen.actions.removeAll()
    bench.set { $0.conflict = EditorModel.Conflict(theirs: "// theirs\n", revision: revisionB) }

    #expect(isShown(view, EditorID.conflict) && !isShown(view, EditorID.code) && !isShown(view, EditorID.notice))
    let left = try #require(find(view, EditorID.mine) as? CodeView)
    let right = try #require(find(view, EditorID.theirs) as? CodeView)
    #expect(left.text == mine && right.text == "// theirs\n" && !left.isEditable && !right.isEditable && right.language == .typescript)
    let shown = shownText(view)
    #expect(shown.contains("The file changed on disk while you edited it. Nothing was written.") && shown.contains("Yours") && shown.contains("On disk"))
    #expect(shownText(find(view, EditorID.keepMine)).contains("Keep mine") && shownText(find(view, EditorID.takeTheirs)).contains("Take theirs"))
    let leftFrame = topFrame(left, in: view)
    let rightFrame = topFrame(right, in: view)
    #expect(abs(leftFrame.width - rightFrame.width) <= 1.5 && leftFrame.maxX <= rightFrame.minX && abs(leftFrame.minY - rightFrame.minY) <= 0.5)
    #expect(abs(leftFrame.minY - (Look.peekHeadHeight + Theme.Code.noticeHeight + Look.peekFootHeight)) <= 2)
    #expect(!isOn(view, EditorID.save), "no plain save while the conflict shows")
    #expect(!bench.key("s") && !bench.key("f") && bench.seen.actions.isEmpty)
    #expect(strays(view).isEmpty, "\(strays(view))")
    try shoot(view, size: paneSize, as: "a26c-conflict.png")

    #expect(press(view, EditorID.keepMine) && press(view, EditorID.takeTheirs))
    #expect(bench.seen.actions == [.keepMine(mine), .takeTheirs])
    bench.set { $0.isSaving = true }
    #expect(!isOn(view, EditorID.keepMine) && !isOn(view, EditorID.takeTheirs))

    // The conflict goes away with no new document: the owner is where he was.
    bench.set {
        $0.isSaving = false
        $0.conflict = nil
    }
    #expect(isShown(view, EditorID.code) && !isShown(view, EditorID.conflict) && view.text == mine && view.isDirty)
    #expect(bench.codeText?.undoManager?.canUndo == true)
}

@MainActor @Test func a26c_anErrorIsTheFirstNotice() {
    var model = reference
    model.error = "The file was not saved: the host is not connected"
    model.diskChanged = true
    let bench = Bench(model)
    #expect(text(bench.view, EditorID.notice) == "The file was not saved: the host is not connected" && textColor(bench.view, EditorID.notice) == Theme.Color.del)
    #expect(!isShown(bench.view, EditorID.reload))
    bench.set { $0.error = "" }
    #expect(text(bench.view, EditorID.notice)?.hasPrefix("Changed on disk.") == true && isShown(bench.view, EditorID.reload))
}

@MainActor @Test func a26c_theFootNamesTheLineEnds() {
    var model = reference
    model.document = EditorDocument(path: "run.sh", revision: revisionA, text: "echo\n", lineEnds: .crlf, hasBOM: false, readOnly: nil)
    model.hostName = ""
    let bench = Bench(model)
    #expect(text(bench.view, EditorID.lineEnds) == "CRLF" && text(bench.view, EditorID.language) == "Shell" && text(bench.view, EditorID.state) == "Saved")
    bench.set { $0.document?.lineEnds = .mixed }
    #expect(text(bench.view, EditorID.lineEnds) == "Mixed line ends")
}
