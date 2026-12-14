import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test func a3929_statusWinsInANarrowPaneAndMetadataReturnsAfterResizing() throws {
    var model = EditorModel()
    model.document = EditorDocument(path: "app.ts", revision: "base", text: "File", lineEnds: .mixed, hasBOM: false, readOnly: nil)
    let editor = EditorView(model: model)
    let window = host(editor, size: NSSize(width: 124, height: 260))
    defer { window.close() }
    let status = try #require(find(editor, EditorID.state) as? NSTextField)
    let language = try #require(find(editor, EditorID.language) as? NSTextField)
    let ends = try #require(find(editor, EditorID.lineEnds) as? NSTextField)
    let encoding = try #require(editor.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == "UTF-8" })
    let metadata = [language, ends, encoding]
    @MainActor func resize(_ width: CGFloat) {
        window.setContentSize(NSSize(width: width, height: 260))
        editor.layoutSubtreeIfNeeded()
        #expect(editor.bounds.width == width)
        #expect(!status.isHidden && status.frame.minX >= 0 && status.frame.maxX <= width)
        for label in metadata where !label.isHidden {
            #expect(label.frame.maxX < status.frame.minX)
        }
    }

    resize(124)
    #expect(status.stringValue == "Saved" && ends.isHidden && encoding.isHidden)
    Attachment.record(try Snapshotter.png(of: editor, size: editor.bounds.size, scale: 1), named: "a3929-narrow.png")
    model.hostName = "Studio with a very long machine name"
    editor.model = model
    resize(124)
    #expect(status.toolTip == "Saved on " + model.hostName)
    try a35Type(editor, "Changed")
    resize(124)
    #expect(status.stringValue == "Edited" && status.toolTip == nil)
    editor.model.isSaving = true
    resize(124)
    #expect(status.stringValue == "Saving…")
    resize(860)
    #expect(metadata.allSatisfy { !$0.isHidden })
    #expect(ends.stringValue == "Mixed line ends")
    model.document?.readOnly = .tooLarge
    editor.model = model
    resize(124)
    #expect(status.stringValue == model.hostName && encoding.isHidden)
    resize(860)
    #expect(!language.isHidden && !ends.isHidden && encoding.isHidden)
    #expect(status.toolTip == nil)
}
