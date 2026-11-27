import AppKit
import Testing

@testable import PitwallMacUI

@MainActor @Test func a948_nativeEditorShowsAnErrorThatArrivesWhileTyping() throws {
    var model = SubAgentsModel(organizationID: "organization")
    model.form = SubAgentForm(organizationID: model.organizationID)
    let editor = SubAgentsEditor(model: model)
    let window = host(editor, size: NSSize(width: 640, height: 900))
    defer { window.close() }

    let error = try #require(find(editor, SubAgentsID.error) as? NSTextField)
    #expect(error.isHidden)
    #expect(type(editor, SubAgentsID.formName, "helper"))

    model.error = "The host could not save the sub-agent."
    editor.model = model
    editor.layoutSubtreeIfNeeded()
    #expect(!error.isHidden && error.frame.height > 0)
    #expect(error.stringValue == model.error)
    #expect(text(editor, SubAgentsID.formName) == "helper")

    model.error = ""
    editor.model = model
    editor.layoutSubtreeIfNeeded()
    #expect(error.isHidden)
}
