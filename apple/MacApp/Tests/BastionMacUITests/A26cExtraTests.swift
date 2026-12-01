import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

// Extra tests of card A26c, for what the acceptance tests do not reach: an
// undo back to the saved text, and "Take theirs" while a save is on its way.

private let extraSize = NSSize(width: 1000, height: 600)
private let extraRevision = String(repeating: "c3", count: 32)
private let extraRevisionB = String(repeating: "d4", count: 32)

@MainActor
private final class ExtraBench {
    let view: EditorView
    let seen = Seen<EditorAction>()
    private var window: NSWindow?

    init(_ model: EditorModel) {
        view = EditorView(model: model)
        view.onAction = { [seen] in seen.actions.append($0) }
        window = host(view, size: extraSize)
    }

    var codeText: NSTextView? {
        (find(view, EditorID.code) as? CodeView).flatMap { find($0, CodeViewID.text) as? NSTextView }
    }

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
}

private func extraDocument(_ text: String = "let a = 1\n") -> EditorDocument {
    EditorDocument(path: "web/a.ts", revision: extraRevision, text: text, lineEnds: .lf, hasBOM: false, readOnly: nil)
}

private func extraModel() -> EditorModel {
    var model = EditorModel()
    model.document = extraDocument()
    model.hostName = "Home Mac"
    return model
}

@MainActor @Test func a26c_anUndoBackToTheSavedTextMakesItCleanAgain() throws {
    let bench = ExtraBench(extraModel())
    let textView = try #require(bench.codeText)
    bench.type("x")
    #expect(bench.view.text == "let a = 1\nx" && bench.view.isDirty)
    #expect(bench.seen.actions == [.dirtyChanged(true)])

    textView.undoManager?.undo()
    bench.view.layoutSubtreeIfNeeded()
    #expect(bench.view.text == "let a = 1\n" && !bench.view.isDirty)
    #expect(bench.seen.actions == [.dirtyChanged(true), .dirtyChanged(false)])
    #expect(text(bench.view, EditorID.state) == "Saved on Home Mac")
}

@MainActor @Test func a26c_takeTheirsIsOffWhileSaving() {
    let bench = ExtraBench(extraModel())
    bench.set { $0.conflict = EditorModel.Conflict(theirs: "// theirs\n", revision: extraRevisionB) }
    #expect(isOn(bench.view, EditorID.takeTheirs) && isOn(bench.view, EditorID.keepMine))

    bench.set { $0.isSaving = true }
    #expect(!isOn(bench.view, EditorID.takeTheirs) && !isOn(bench.view, EditorID.keepMine))
    #expect(bench.seen.actions.isEmpty, "a new model sends nothing")

    bench.set { $0.isSaving = false }
    #expect(isOn(bench.view, EditorID.takeTheirs) && isOn(bench.view, EditorID.keepMine))
}
