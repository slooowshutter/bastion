import AppKit
import Testing

@testable import BastionMacUI

@MainActor @Test func a3934_focusEditAndCloseKeepTheProjectFieldInsideTheHiddenSettingsWindow() async throws {
    let source = A927Rig.web()
    let host = try await source.connect()
    let page = try A927Window(source: source.source)
    defer { page.finish() }
    let base = try a927Field(page.root, .baseBranch)
    let window = try #require(page.controller.window)
    let pid = getpid()
    func check() {
        let list = A957Watch.appKit(NSApp.windows, pid: pid)
        let visible = A957Watch.seen(list, pid: pid, displays: A957Watch.appKitScreens())
        #expect(visible.isEmpty)
        #expect(!window.isVisible)
    }

    check()
    #expect(window.makeFirstResponder(base))
    let editor = try #require(base.currentEditor() as? NSTextView)
    #expect(editor.contentType?.rawValue == ProjectsRow.baseBranch.id)
    try a927Typing(page, .baseBranch, "release")
    #expect(type(try page.root, ProjectsRow.baseBranch.id, "release"))
    try await a35Until("the project edit") { await host.updates.count == 1 }
    await Task.yield()
    check()
    #expect(window.makeFirstResponder(nil))
    page.layout()
    #expect(source.actions.count == 1)
    check()
    let update = await host.updates[0]
    source.apply(update)
    try a927Typing(page, .branchPrefix, "feature/ui")
    #expect((try a927Field(page.root, .branchPrefix).currentEditor() as? NSTextView)?.contentType?.rawValue == ProjectsRow.branchPrefix.id)
    check()
    #expect(window.makeFirstResponder(nil))
    try await a35Until("the branch prefix") { await host.updates.count == 2 }
    check()
    let name = try a927Field(page.root, .name)
    #expect(window.makeFirstResponder(name))
    #expect((name.currentEditor() as? NSTextView)?.contentType == nil)
    #expect(window.makeFirstResponder(base))
    check()
    await source.stop()
    window.close()
    await Task.yield()
    check()
}
