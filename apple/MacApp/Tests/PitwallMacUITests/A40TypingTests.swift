import AppKit
import PitwallKit
import Testing

@testable import PitwallMacUI

// Tests of card A40 from the review of part 5: typing in the form of an
// entry goes on when the parts of the form change under it.

@MainActor @Test func a40_typingACommandThatShowsTheProviderKeepsTheFieldEditing() throws {
    let sheet = AgentEditSheet(model: AgentEditModel())
    // The owner of the sheet (card A42): each change is the new model.
    sheet.onAction = { [weak sheet] action in
        guard let sheet, case .changed(let draft) = action else { return }
        var model = sheet.model
        model.draft = draft
        sheet.model = model
    }
    let window = host(sheet, size: AgentEditSheet.size)
    let command = try #require(find(sheet, AgentEditID.command) as? NSTextField)
    #expect(window.makeFirstResponder(command))
    let editor = try #require(command.currentEditor() as? NSTextView)
    #expect(window.firstResponder === editor)
    #expect(find(sheet, AgentEditID.provider) == nil, "a plain ACP agent has no provider")

    // "opencode" makes the entry one that can have a model provider.
    editor.insertText("opencode", replacementRange: editor.selectedRange())
    sheet.layoutSubtreeIfNeeded()
    #expect(sheet.model.draft.canHaveProvider && find(sheet, AgentEditID.provider) != nil, "the provider fields show")
    #expect(window.firstResponder === editor && command.currentEditor() === editor, "the field is still being edited")

    // The rest of the typing goes into the field.
    editor.insertText(" acp", replacementRange: editor.selectedRange())
    #expect(command.stringValue == "opencode acp" && sheet.model.draft.command == "opencode acp")

    // The parts that leave go out of the view, and the field still edits.
    editor.selectAll(nil)
    editor.insertText("amp", replacementRange: editor.selectedRange())
    sheet.layoutSubtreeIfNeeded()
    #expect(!sheet.model.draft.canHaveProvider && find(sheet, AgentEditID.provider) == nil && find(sheet, AgentEditID.providerNote) == nil)
    #expect(window.firstResponder === editor && sheet.model.draft.command == "amp")
}
