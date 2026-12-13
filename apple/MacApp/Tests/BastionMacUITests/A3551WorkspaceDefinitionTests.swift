import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private let path51 = "web/ui/panel.tsx"
private let target51 = "web/game.ts"
private let body51 = "// 🎲\n// score()\nconst why = 'score'\nobj.score()\nscore()\n"
private let declaration51 = "export async function score() {}"

private func result51() -> BNSearchResults {
    a923Results([a923File(target51, [a923Line(3, declaration51, [(22, 27)])])])
}

@Test func a3551_anOccurrenceIsNotADeclaration() {
    func match(_ results: BNSearchResults) -> CodeWorkspaceDefinition {
        CodeWorkspaceDefinition.match(results, name: "score", source: path51)
    }
    #expect(match(result51()) == .found(path: target51, line: 3, declaration: declaration51))
    let unrelated = a923File("file.ts", [a923Line(1, "let score2 = 2", []), a923Line(2, "// let score = 1", []),
                                          a923Line(3, "  const score = () => 1", []), a923Line(4, "class Score {}", [])])
    #expect(match(a923Results([unrelated])) == .missing)
    let definition = a923Line(1, "const score = 42", [])
    #expect(match(a923Results([a923File(path51, [definition]), a923File("file.js", [definition])])) == .missing)
    #expect(match(a923Results([a923File("one.ts", [definition]), a923File("two.tsx", [definition])])) == .ambiguous)
    var cut = result51()
    cut.complete = false
    #expect(match(cut) == .incomplete)
    cut.complete = true
    cut.lineCount += 1
    #expect(match(cut) == .incomplete)
    cut.lineCount -= 1
    cut.files[0].lines[0].cut = true
    #expect(match(cut) == .incomplete)
}

@MainActor private func withEditor51(
    version: UInt32 = Limits.protocolVersion,
    _ body: @MainActor (FixtureDock, CodeView, NSTextView, A923Host) async throws -> Void
) async throws {
    let host = A923Host(version: version)
    await host.set { command in
        if case .searchFiles = command.body { return .searchResults(result51()) }
        return nil
    }
    let connection = try await a923Connect(host)
    do {
        let dock = try FixtureDock.chat()
        var sample = ReviewSample()
        sample.listing.items = [FileItem(path: path51), FileItem(path: target51)]
        sample.files[path51] = body51
        sample.files[target51] = "// Game\n\n" + declaration51
        dock.review.sample = sample
        dock.review.forget()
        dock.refresh()
        dock.review.connection = { _ in connection }
        dock.review.openFile(path51, line: 1)
        dock.root.layoutSubtreeIfNeeded()
        let code = try #require(find(dock.root, EditorID.code) as? CodeView)
        let text = try #require(find(code, CodeViewID.text) as? NSTextView)
        try await body(dock, code, text, host)
    } catch {
        await connection.stop()
        throw error
    }
    await connection.stop()
}

@MainActor private func event51(_ view: NSTextView, _ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags = .command,
                                needle: String = "score") throws -> NSEvent {
    let range = (view.string as NSString).range(of: needle, options: .backwards)
    try #require(range.location != NSNotFound)
    let manager = try #require(view.layoutManager)
    let container = try #require(view.textContainer)
    let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
    let box = manager.boundingRect(forGlyphRange: glyphs, in: container)
    let point = view.convert(NSPoint(x: view.textContainerOrigin.x + box.midX, y: view.textContainerOrigin.y + box.midY), to: nil)
    return try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags, timestamp: 0,
                                         windowNumber: view.window?.windowNumber ?? 0, context: nil,
                                         eventNumber: 0, clickCount: 1, pressure: 1))
}

@MainActor @Test func a3551_commandHoverAndClickFindAnotherTypeScriptDeclaration() async throws {
    try await withEditor51 { dock, code, text, host in
        text.mouseMoved(with: try event51(text, .mouseMoved, []))
        await code.pendingPreview?.value
        #expect(await host.searches.isEmpty)
        for needle in ["// score", "'score'", "obj.score", "const"] {
            text.mouseMoved(with: try event51(text, .mouseMoved, .command, needle: needle))
            await code.pendingPreview?.value
        }
        #expect(await host.searches.isEmpty)
        text.mouseMoved(with: try event51(text, .mouseMoved))
        await code.pendingPreview?.value
        let card = try #require(find(code, "code.definition"))
        #expect(card.subviews.contains { ($0 as? NSTextField)?.stringValue == declaration51 })
        let searches = await host.searches
        #expect(searches.map(\.query) == ["score"])
        #expect(searches.first?.workspaceID == a35Workspace)
        text.mouseDown(with: try event51(text, .leftMouseDown))
        await code.pendingPreview?.value
        #expect(dock.review.fileInFront?.path == target51)
        #expect((find(dock.root, EditorID.code) as? CodeView)?.cursorLine == 3)
        dock.review.goBack()
        #expect(dock.review.fileInFront?.path == path51)
    }
}

@MainActor @Test func a3551_anEditOrWorkspaceSwitchPreventsALateJump() async throws {
    for edit in [true, false] {
        try await withEditor51 { dock, code, text, host in
            await host.hold { if case .searchFiles = $0.body { true } else { false } }
            text.mouseDown(with: try event51(text, .leftMouseDown))
            let pending = try #require(code.pendingPreview)
            try await a923Until("definition lookup") { await host.searches.count == 1 }
            if edit {
                code.text = "let score = 1"
            } else {
                var other = try #require(dock.review.selection())
                other.workspace.workspaceID = "elsewhere"
                dock.review.selection = { [other] in other }
            }
            await host.release()
            await pending.value
            #expect(dock.review.fileInFront?.path != target51)
            #expect(find(code, "code.definition") == nil)
        }
    }
}

@MainActor @Test func a3551_protocolOneDoesNotSendASearchOrGuess() async throws {
    try await withEditor51(version: 1) { dock, code, text, host in
        text.mouseDown(with: try event51(text, .leftMouseDown))
        await code.pendingPreview?.value
        #expect(await host.searches.isEmpty)
        #expect(dock.review.fileInFront?.path == path51)
        #expect(find(code, "code.definition") != nil)
    }
}
