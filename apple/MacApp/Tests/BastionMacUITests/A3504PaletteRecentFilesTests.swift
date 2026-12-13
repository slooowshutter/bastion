import AppKit
import BastionKit
import Testing
@testable import BastionMacUI

@MainActor private func a3504Files(_ review: ReviewController, _ items: [FileItem]) {
    var sample = ReviewSample()
    sample.listing.items = items
    for item in items where item.kind == .file { sample.files[item.path] = "Example" }
    review.sample = sample
    review.forget()
    review.follow()
}

@MainActor @Test func a3504_liveEditorBeatsSavedHistoryEvenWhenAnotherTabIsInFront() throws {
    let scene = try A905Scene(theme: "graphite")
    let palette = scene.controller.palette
    defer { palette.close(); scene.finish() }
    let review = try #require(scene.controller.review)
    let key = PaletteController.recentKey(try #require(review.key))
    let first = Fixture.reviewFile
    let second = "web/lib/http.ts"
    review.openFile(first, line: nil)
    palette.recentFiles = [:]
    palette.open(animated: false)
    #expect(palette.items.first?.key == first && palette.items.first?.group == "Recently opened")
    #expect(palette.recentFiles.isEmpty)
    palette.close()
    review.openFile(second, line: nil)
    let tab = DockReviewHost.filePanelID(second)
    let group = try #require(scene.dock.model.group(holding: tab))
    let preview = DockPanel(id: DockReviewHost.filePanelID("AGENTS.md"), title: "Preview", view: NSView())
    scene.dock.open(preview, in: group.id)
    try #require(scene.dock.model.group(group.id)?.recent.first == preview.id)
    let saved = ["missing.md", first, first, second]
    palette.recentFiles[key] = saved
    palette.open(animated: false)
    #expect(palette.items.filter { $0.group == "Recently opened" }.map(\.key) == [second, first])
    #expect(palette.items.filter { $0.key == "AGENTS.md" }.map(\.group) == ["Files"])
    #expect(palette.recentFiles[key] == saved)
    palette.runSelected()
    #expect(!palette.isOpen && scene.dock.model.group(holding: tab)?.active == tab)
}

@MainActor @Test func a3504_usesOnlyListedRegularFilesAndKeepsTheHiddenHistory() throws {
    let scene = try A905Scene(theme: "graphite")
    let palette = scene.controller.palette
    defer { palette.close(); scene.finish() }
    let review = try #require(scene.controller.review)
    a3504Files(review, [
        FileItem(path: "zeta.md"), FileItem(path: "alpha.md"), FileItem(path: "Alpha.md"), FileItem(path: "alpha.md"),
        FileItem(path: "issue #1.md"), FileItem(path: "b.txt"), FileItem(path: "gone", state: .deleted),
        FileItem(path: "link", kind: .link), FileItem(path: "link/doc.md"), FileItem(path: "linked", kind: .submodule),
        FileItem(path: "linked/entry"), FileItem(path: "collision"), FileItem(path: "collision", kind: .link),
        FileItem(path: "a/../outside"), FileItem(path: "/absolute"), FileItem(path: "a//b"), FileItem(path: "a/.GiT/config"),
        FileItem(path: ""), FileItem(path: "a\nb")
    ])
    let key = PaletteController.recentKey(try #require(review.key))
    let saved = ["missing", "gone", "link", "linked", "collision", "link/doc.md"]
    palette.recentFiles[key] = saved
    palette.open(animated: false)
    #expect(palette.items.map(\.key) == ["Alpha.md", "alpha.md", "b.txt", "issue #1.md", "zeta.md"])
    #expect(palette.items.allSatisfy { $0.group == "Files" })
    palette.setText("link")
    #expect(palette.items.isEmpty && palette.recentFiles[key] == saved)
    palette.setText("issue #")
    #expect(palette.items.map(\.key) == ["issue #1.md"])
}

@MainActor @Test func a3504_exactByteIdentitySurvivesOpenBackAndReplacementListing() throws {
    let scene = try A905Scene(theme: "graphite")
    let palette = scene.controller.palette
    defer { palette.close(); scene.finish() }
    let review = try #require(scene.controller.review)
    let one = "caf\u{e9}.md"
    let two = "cafe\u{301}.md"
    a3504Files(review, [FileItem(path: one), FileItem(path: two)])
    let key = PaletteController.recentKey(try #require(review.key))
    review.openFile(one, line: nil)
    palette.open(animated: false)
    #expect(palette.items.map { Data($0.key.utf8) } == [Data(one.utf8), Data(two.utf8)])
    palette.run(1)
    #expect(review.fileInFront?.path.utf8.elementsEqual(two.utf8) == true && review.canGoBack)
    #expect(palette.recentFiles[key]?.map { Data($0.utf8) } == [Data(two.utf8), Data(one.utf8)])
    review.goBack()
    #expect(review.fileInFront?.path.utf8.elementsEqual(one.utf8) == true && !review.canGoBack)
    a3504Files(review, [FileItem(path: one)])
    palette.open(animated: false)
    let stale = try #require(palette.items.first)
    a3504Files(review, [FileItem(path: two)])
    stale.run()
    #expect(palette.isOpen)
    palette.reviewChanged()
    #expect(palette.items.count == 1 && palette.items.first?.key.utf8.elementsEqual(two.utf8) == true)
}

@MainActor @Test func a3504_workspaceConnectionAndPaletteChangesInvalidateFileRows() throws {
    let scene = try A905Scene(theme: "graphite")
    let palette = scene.controller.palette
    defer { palette.close(); scene.finish() }
    let review = try #require(scene.controller.review)
    let local = try #require(review.selection())
    let current = Fixture.reviewFile
    let other = "web/lib/http.ts"
    review.openFile(current, line: nil)
    palette.open("http", animated: false)
    let dismissed = try #require(palette.items.first)
    palette.close()
    dismissed.run()
    palette.open("http", animated: false)
    dismissed.run()
    #expect(palette.isOpen && review.fileInFront?.path == current)
    let previous = try #require(palette.items.first)
    palette.setText("scft")
    previous.run()
    #expect(palette.isOpen && review.fileInFront?.path == current)
    let here = try #require(palette.items.first)
    var remote = local
    remote.hostID += "-remote"
    review.selection = { [remote] in remote }
    here.run()
    #expect(palette.isOpen)
    review.follow()
    here.run()
    #expect(review.fileInFront == nil)
    palette.reviewChanged()
    #expect(!palette.isOpen)
    let id = PaletteController.recentKey(try #require(review.key))
    palette.recentFiles[id] = [other]
    palette.open(animated: false)
    #expect(palette.items.filter { $0.group == "Recently opened" }.map(\.key) == [other])
    let offline = try #require(palette.items.first)
    review.isReady = { _ in false }
    offline.run()
    palette.update()
    #expect(review.fileInFront == nil && palette.items.isEmpty)
    review.isReady = { _ in true }
    palette.reviewChanged()
    let different = try #require(palette.items.first)
    remote.workspace.workspaceID += "-other"
    review.selection = { [remote] in remote }
    review.follow()
    different.run()
    #expect(review.fileInFront == nil)
    palette.reviewChanged()
    palette.open(animated: false)
    #expect(!palette.items.contains { $0.group == "Recently opened" })
}

@MainActor @Test func a3504_recentCapNeverTruncatesHistoryOrChangesTypedSearchLimits() throws {
    let scene = try A905Scene(theme: "graphite")
    let palette = scene.controller.palette
    defer { palette.close(); scene.finish() }
    let review = try #require(scene.controller.review)
    let paths = (0...PaletteController.fileLimit).map { "file\($0).md" }
    a3504Files(review, paths.map { FileItem(path: $0) })
    let key = PaletteController.recentKey(try #require(review.key))
    let saved = Array(paths.prefix(PaletteController.recentFilesPerWorkspace))
    let current = try #require(paths.last)
    review.openFile(current, line: nil)
    palette.recentFiles[key] = saved
    palette.open(animated: false)
    #expect(palette.items.count == paths.count && palette.recentFiles[key] == saved)
    #expect(palette.items.filter { $0.group == "Recently opened" }.map(\.key) == [current] + saved.dropLast())
    #expect(Set(palette.items.map(\.key)) == Set(paths))
    palette.setText("file")
    #expect(palette.items.count == PaletteController.fileLimit && palette.items.allSatisfy { $0.group == nil })
}
