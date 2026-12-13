import AppKit
import BastionKit
import Testing

@testable import BastionMacUI

private let source47 = "web/ui/panel.tsx"

private func imports47(_ paths: [String], extra: [FileItem] = []) -> ChatFileListing {
    var listing = FileListing()
    listing.items = ([source47] + paths).map { FileItem(path: $0) } + extra
    return ChatFileListing(.init(hostID: "mac", workspaceID: "work"), listing: listing)
}

@Test func a3547_followTypeScriptCandidatesAndRejectAmbiguousRoots() throws {
    let listing = imports47(["web/ui/score.tsx", "web/lib/game.ts", "src/home/index.ts", "web/é.ts", "web/logo.svg"])
    for (spec, expected) in [("./score", "web/ui/score.tsx"), ("../lib/game", "web/lib/game.ts"),
                             ("@/home", "src/home/index.ts"), ("@/é", "web/é.ts"), ("../logo.svg", "web/logo.svg")] {
        let file = try #require(CodeImportLink.target(spec, from: source47, files: listing))
        #expect(file.path == expected && file.line == 1)
    }
    let ambiguous = imports47(["web/home.ts", "src/home.ts"])
    #expect(CodeImportLink.target("@/home", from: source47, files: ambiguous) == nil)
    #expect(CodeImportLink.target("./score", from: "web/ui/other.tsx", files: listing) == nil)
}

@Test func a3547_noEscapeSecretSymlinkDeletedOrDuplicateTarget() {
    let files = imports47([".env", "web/ui/drop.ts", "web/ui/drop.ts", "web/ui/link/x.ts", "top.ts"], extra: [
        FileItem(path: "web/ui/link", kind: .link), FileItem(path: "web/ui/missing.ts", state: .deleted),
    ])
    for value in ["x", "file:///top.ts", "/top.ts", "../../../top", "../../.env", "./link/x", "./drop", "./missing", "./x:3", "./panel.tsx"] {
        #expect(CodeImportLink.target(value, from: source47, files: files) == nil)
    }
}

@Test func a3547_onlyModuleLiteralsAreTargets() {
    for statement in ["import ", " import type { Game } from ", "export * from ", "import { x as y } from "] {
        #expect(CodeImportLink.specifier(before: statement, literal: "\"./game\"") == "./game")
        #expect(CodeImportLink.specifier(before: statement, literal: "'./game'") == "./game")
    }
    for statement in ["// import ", "let text = ", "from ", "export const x = ", "const x = import("] {
        #expect(CodeImportLink.specifier(before: statement, literal: "'./game'") == nil)
    }
}

@MainActor @Test func a3547_importClickRespectsCurrentSelectionAndBack() throws {
    let dock = try FixtureDock.chat()
    let destination = "web/lib/game.ts"
    var sample = ReviewSample()
    sample.listing.items = [FileItem(path: source47), FileItem(path: destination)]
    sample.files[source47] = "// 🎲\nimport { Game } from '../lib/game';\nGame()\n"
    sample.files[destination] = "export function Game() {}\n"
    dock.review.sample = sample
    dock.review.forget()
    dock.refresh()
    dock.review.openFile(source47, line: 2)
    dock.root.layoutSubtreeIfNeeded()
    let code = try #require(find(dock.root, EditorID.code) as? CodeView)
    let view = try #require(find(code, CodeViewID.text) as? NSTextView)
    let manager = try #require(view.layoutManager)
    let container = try #require(view.textContainer)
    let range = (view.string as NSString).range(of: "../lib/game")
    try #require(range.location != NSNotFound)
    let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
    let box = manager.boundingRect(forGlyphRange: glyphs, in: container)
    let point = view.convert(NSPoint(x: view.textContainerOrigin.x + box.midX, y: view.textContainerOrigin.y + box.midY), to: nil)
    func command(_ type: NSEvent.EventType) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: .command,
                                       timestamp: 0, windowNumber: view.window?.windowNumber ?? 0,
                                       context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }
    let selected = try #require(dock.review.selection())
    var stale = selected
    stale.workspace.workspaceID = "elsewhere"
    dock.review.selection = { [stale] in stale }
    #expect(code.importFiles?() == nil)
    dock.review.selection = { selected }
    view.mouseMoved(with: try command(.mouseMoved))
    try #require(manager.temporaryAttribute(.underlineStyle, atCharacterIndex: range.location, effectiveRange: nil) != nil)
    view.mouseDown(with: try command(.leftMouseDown))
    #expect(dock.review.fileInFront?.path == destination)
    #expect((find(dock.root, EditorID.code) as? CodeView)?.cursorLine == 1)
    dock.review.goBack()
    #expect(dock.review.fileInFront?.path == source47)
}
