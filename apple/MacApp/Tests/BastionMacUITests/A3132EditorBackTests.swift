import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor @Test
func a3132_backButtonPaletteAndKeyboardReturnToDifferentFiles() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let review = try #require(scene.controller.review)
    let first = "web/lib/http.ts"
    let second = Fixture.reviewFile
    let third = try #require(Fixture.reviewSample().files.keys.first { $0 != first && $0 != second })
    func command() -> PaletteCommand? {
        scene.controller.palette.commands().first { $0.id == "editor.back" }
    }
    review.openFile(first, line: nil)
    #expect(!review.canGoBack && command() == nil)
    review.openFile(second, line: nil)
    review.openFile(second, line: 1)
    review.openFile(third, line: nil)
    scene.root.layoutSubtreeIfNeeded()
    let button = try #require(find(scene.root, "editor.back") as? NSButton)
    #expect(button.isEnabled && !button.isHidden)
    button.performClick(nil)
    #expect(review.fileInFront?.path == second)
    let back = try #require(command())
    #expect(back.keys == ["⌃", "-"])
    back.run()
    #expect(review.fileInFront?.path == first && !review.canGoBack)
    review.openFile(second, line: nil)
    let menu = PaletteMenu.make(window: { [weak controller = scene.controller] in controller })
    let key = try #require(menu.submenu?.items.first { $0.title == "Go Back" })
    #expect(key.keyEquivalent == "-" && key.keyEquivalentModifierMask == .control)
    _ = NSApp.sendAction(try #require(key.action), to: key.target, from: key)
    #expect(review.fileInFront?.path == first && !review.canGoBack)
}

@MainActor @Test
func a3132_unsavedEditsKeepHistoryUntilDiscardIsConfirmed() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let review = try #require(scene.controller.review)
    let first = "web/lib/http.ts"
    review.openFile(first, line: nil)
    review.openFile(Fixture.reviewFile, line: nil)
    let editor = try #require(scene.dock.panel(DockReviewHost.filePanelID(Fixture.reviewFile))?.view as? EditorView)
    try a35Type(editor, "a change")
    #expect(editor.isDirty)
    review.confirmDiscard = { _ in false }
    review.goBack()
    #expect(review.fileInFront?.path == Fixture.reviewFile && review.canGoBack)
    review.confirmDiscard = { _ in true }
    review.goBack()
    #expect(review.fileInFront?.path == first && !review.canGoBack)
}

@MainActor @Test
func a3132_historyFoldersAndSelectedDiffStayWithTheirHostAndWorkspace() throws {
    let scene = try A905Scene(theme: "graphite")
    defer { scene.finish() }
    let review = try #require(scene.controller.review)
    let current = try #require(review.selection())
    let other = try #require(Fixture.reviewSample().diff.files.first { $0.path != review.selectedChange }?.path)
    review.openFile("web/lib/http.ts", line: nil)
    review.openFile(Fixture.reviewFile, line: nil)
    review.send(.toggleFolder("deep"))
    review.send(.select(other))
    var remote = current
    remote.hostID += "-other"
    review.selection = { [remote] in remote }
    review.follow()
    #expect(!review.canGoBack && !review.expanded.contains("deep"))
    review.selection = { current }
    review.follow()
    #expect(review.canGoBack && review.expanded.contains("deep"))
    #expect(review.selectedChange == other)
}
